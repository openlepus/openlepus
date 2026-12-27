///|
/// A typed subset of Linux route operations. The I/O adapter owns permissions,
/// deadlines and reconciliation when a request's outcome is uncertain.
#derive(Eq, Debug)
pub(all) enum Mutation {
  CreateBridge(String, Bytes)
  JoinBridge(Int32, Int32)
  LinkUp(Int32)
  LinkDown(Int32)
  SetLocalMac(Int32, Bytes)
  AddAddress(Int32, Bytes, Int32)
  DeleteAddress(Int32, Bytes, Int32)
  ReplaceDefaultRoute(Int32, Bytes)
  DeleteDefaultRoute(Int32, Bytes)
}

///|
/// Encode a request without performing I/O. IPv4 addresses are in network
/// byte order; netlink integers use little-endian encoding for the supported
/// little-endian Linux targets.
pub fn Mutation::request(
  self : Mutation,
  sequence : UInt32,
) -> @wire.Message raise {
  let index = match self {
    CreateBridge(_, _) => 0
    JoinBridge(index, _) => index
    LinkUp(index)
    | LinkDown(index)
    | SetLocalMac(index, _)
    | AddAddress(index, _, _)
    | DeleteAddress(index, _, _)
    | ReplaceDefaultRoute(index, _)
    | DeleteDefaultRoute(index, _) => index
  }
  guard index > 0 || self is CreateBridge(_, _) else {
    fail("invalid interface index")
  }
  let (kind, flags, payload) = match self {
    CreateBridge(name, mac) => {
      guard name.length() is (1..<=15) &&
        name.iter().all(c => c is ('a'..<='z' | '0'..<='9' | '-' | '_')) else {
        fail("invalid bridge name")
      }
      guard mac.length() == 6 &&
        (mac[0] & b'\x01') == 0 &&
        mac != Bytes::make(6, 0) else {
        fail("unicast bridge address required")
      }
      let info = @wire.encode_attributes([
        { raw_kind: 1, payload: @wire.string_payload("bridge"), },
        // IFLA_INFO_DATA: program one shared default VLAN on the switch.
        {
          raw_kind: 0x8002,
          payload: @wire.encode_attributes([{ raw_kind: 7, payload: b"\x01", }]),
        },
      ])
      let attrs = @wire.encode_attributes([
        { raw_kind: 3, payload: @wire.string_payload(name), }, // IFLA_IFNAME
        { raw_kind: 1, payload: mac, }, // IFLA_ADDRESS
        { raw_kind: 0x8012, payload: info, }, // nested IFLA_LINKINFO
      ])
      (16, 0x605, Bytes::make(16, 0) + attrs)
    }
    JoinBridge(_, master) => {
      guard master > 0 && master != index else { fail("invalid bridge index") }
      let body : FixedArray[Byte] = FixedArray::make(16, 0)
      @wire.write_u32(body, 4, index.reinterpret_as_uint())
      let attrs = @wire.encode_attributes([
        {
          raw_kind: 10,
          payload: @wire.uint_payload(master.reinterpret_as_uint()),
        }, // IFLA_MASTER
      ])
      (16, 5, Bytes::from_array(body) + attrs)
    }
    LinkUp(_) | LinkDown(_) => {
      let body : FixedArray[Byte] = FixedArray::make(16, 0)
      @wire.write_u32(body, 4, index.reinterpret_as_uint())
      @wire.write_u32(body, 8, if self is LinkUp(_) { 1U } else { 0U })
      @wire.write_u32(body, 12, 1U) // change only IFF_UP
      (16, 5, Bytes::from_array(body))
    }
    SetLocalMac(_, address) => {
      guard address.length() == 6 && (address[0] & b'\x03') == b'\x02' else {
        fail("local unicast Ethernet address required")
      }
      let body : FixedArray[Byte] = FixedArray::make(16, 0)
      @wire.write_u32(body, 4, index.reinterpret_as_uint())
      let attrs = @wire.encode_attributes([{ raw_kind: 1, payload: address, }]) // IFLA_ADDRESS
      (16, 5, Bytes::from_array(body) + attrs)
    }
    AddAddress(_, address, prefix) | DeleteAddress(_, address, prefix) => {
      guard address.length() == 4 && prefix >= 1 && prefix <= 32 else {
        fail("invalid IPv4 interface address")
      }
      let body : FixedArray[Byte] = FixedArray::make(8, 0)
      body[0] = 2 // AF_INET
      body[1] = prefix.to_byte()
      @wire.write_u32(body, 4, index.reinterpret_as_uint())
      let attrs = @wire.encode_attributes([
        { raw_kind: 1, payload: address, }, // IFA_ADDRESS
        { raw_kind: 2, payload: address, }, // IFA_LOCAL
      ])
      let (kind, flags) = match self {
        AddAddress(_, _, _) => (20, 0x605) // CREATE | EXCL | ACK | REQUEST
        _ => (21, 5) // ACK | REQUEST
      }
      (kind, flags, Bytes::from_array(body) + attrs)
    }
    ReplaceDefaultRoute(_, gateway) | DeleteDefaultRoute(_, gateway) => {
      guard gateway.length() == 4 else { fail("invalid IPv4 gateway") }
      let body : FixedArray[Byte] = FixedArray::make(12, 0)
      body[0] = 2 // AF_INET
      body[4] = 254 // RT_TABLE_MAIN
      body[5] = 3 // RTPROT_BOOT
      body[7] = 1 // RTN_UNICAST
      let attrs = @wire.encode_attributes([
        { raw_kind: 5, payload: gateway, }, // RTA_GATEWAY
        {
          raw_kind: 4,
          payload: @wire.uint_payload(index.reinterpret_as_uint()),
        },
      ])
      let (kind, flags) = match self {
        ReplaceDefaultRoute(_, _) => (24, 0x505) // CREATE | REPLACE | ACK | REQUEST
        _ => (25, 5) // ACK | REQUEST
      }
      (kind, flags, Bytes::from_array(body) + attrs)
    }
  }
  { header: { kind, flags, sequence, port: 0U, }, payload, }
}

///|
#derive(Eq, Debug)
pub(all) enum MutationStatus {
  Pending
  Applied
  Rejected(Int32)
}

///|
/// A single bounded acknowledgement. The transport validates the netlink
/// sender; the echoed request must also identify the submitted transaction.
pub struct MutationAck {
  request : @wire.Message
  mut status : MutationStatus
  mut datagrams : Int32
  mut failed : Bool
}

///|
pub fn MutationAck::new(request : @wire.Message) -> MutationAck {
  { request, status: Pending, datagrams: 0, failed: false, }
}

///|
pub fn MutationAck::accept(
  self : MutationAck,
  data : Bytes,
  kernel~ : Bool,
  truncated~ : Bool,
) -> Unit raise {
  guard !self.failed && self.status == Pending else {
    fail("ack already finished")
  }
  self.failed = true
  guard kernel &&
    !truncated &&
    !data.is_empty() &&
    data.length() <= 65536 &&
    self.datagrams < 16 else {
    fail("invalid acknowledgement datagram")
  }
  self.datagrams += 1
  let messages = @wire.decode(data)
  guard messages.length() <= 256 else { fail("too many acknowledgements") }
  for message in messages {
    if message.header.sequence != self.request.header.sequence {
      continue
    }
    guard self.status == Pending &&
      message.header.kind == 2 &&
      message.payload.length() >= 20 else {
      fail("unexpected acknowledgement")
    }
    let code = @wire.i32(message.payload, 0)
    let length = @wire.u32(message.payload, 4)
    let kind = @wire.u16(message.payload, 8)
    let sequence = @wire.u32(message.payload, 12)
    guard code <= 0 &&
      length == (16 + self.request.payload.length()).reinterpret_as_uint() &&
      kind == self.request.header.kind &&
      sequence == self.request.header.sequence else {
      fail("acknowledgement does not match request")
    }
    self.status = if code == 0 { Applied } else { Rejected(code) }
  }
  self.failed = false
}

///|
pub fn MutationAck::status(self : MutationAck) -> MutationStatus raise {
  guard !self.failed else { fail("acknowledgement failed") }
  self.status
}
