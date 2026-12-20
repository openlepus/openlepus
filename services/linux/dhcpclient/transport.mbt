///|
#borrow(name)
extern "C" fn if_nametoindex(name : Bytes) -> UInt32 = "if_nametoindex"

///|
extern "C" fn packet_socket(
  domain : Int32,
  kind : Int32,
  protocol : Int32,
) -> Int32 = "socket"

///|
#borrow(peer)
extern "C" fn packet_bind(fd : Int32, peer : Bytes, len : UInt32) -> Int32 = "bind"

///|
#borrow(data, source, source_len)
extern "C" fn packet_receive(
  fd : Int32,
  data : FixedArray[Byte],
  len : UInt64,
  flags : Int32,
  source : FixedArray[Byte],
  source_len : FixedArray[UInt32],
) -> Int64 = "recvfrom"

///|
#borrow(fd, value)
extern "C" fn socket_option(
  fd : @types.Fd,
  level : Int32,
  option : Int32,
  value : Bytes,
  length : UInt32,
) -> Int32 = "setsockopt"

///|
/// Linux sockaddr_ll with ETH_P_IP in network order and the interface index
/// in native little-endian order, on both supported Linux architectures.
fn link_address(index : UInt32) -> Bytes? {
  guard index > 0U && index <= 0x7fffffffU else { return None }
  let data = @buffer.Buffer(capacity=20)
  data.write_uint16_le(17)
  data.write_uint16_be(0x0800)
  data.write_uint_le(index)
  data.write_uint16_le(0)
  data.write_byte(0)
  data.write_byte(0)
  data.write_bytesview(b"\x00\x00\x00\x00\x00\x00\x00\x00")
  Some(data.to_bytes())
}

///|
fn option(fd : @types.Fd, key : Int32, value : Bytes) -> Unit raise {
  guard socket_option(fd, 1, key, value, value.length().reinterpret_as_uint()) ==
    0 else {
    @os_error.check_errno("WAN DHCP socket option")
    fail("WAN DHCP socket option")
  }
}

///|
/// A UDP socket transmits from port 68. A link-bound packet socket receives
/// both broadcast and unconfigured unicast replies. Close both on replacement.
pub struct Transport {
  udp : @socket.UdpServer
  packet : Int32
  mac : Bytes
}

///|
pub async fn Transport::open(
  wan : String,
  lan : String,
  mac : Bytes,
  virt~ : Bool = false,
) -> Transport {
  guard @ports.wired(wan, lan, virt~) &&
    mac.length() == 6 &&
    (mac[0] & 1) == 0 &&
    mac != b"\x00\x00\x00\x00\x00\x00" else {
    fail("invalid WAN DHCP interface")
  }
  let name = @utf8.encode(wan + "\u0000")
  let index = if_nametoindex(name)
  guard link_address(index) is Some(peer) else { fail("missing WAN interface") }
  // Protocol zero prevents receiving packets before the interface bind.
  let packet = packet_socket(17, 2 | 0x800 | 0x80000, 0)
  guard packet >= 0 else { fail("cannot open WAN packet socket") }
  errdefer ignore(@linux.close_fd(packet))
  guard packet_bind(packet, peer, 20U) == 0 else {
    fail("cannot bind WAN packet socket")
  }
  let udp = @socket.UdpServer(@socket.Addr(@socket.IpAddr::v4(0U), 68))
  errdefer udp.close()
  option(udp.fd(), 25, name) // SO_BINDTODEVICE
  option(udp.fd(), 6, b"\x01\x00\x00\x00") // SO_BROADCAST
  { udp, packet, mac, }
}

///|
pub fn Transport::close(self : Transport) -> Unit {
  self.udp.close()
  ignore(@linux.close_fd(self.packet))
}

///|
/// The phase itself constrains whether the destination is unicast.
pub async fn Transport::send(
  self : Transport,
  xid : UInt32,
  phase : @dhcp.ClientWirePhase,
  server : UInt32?,
) -> Unit {
  let target = match (phase, server) {
    (ClientRenew(_), Some(address)) if address != 0U => address
    (ClientDiscover | ClientSelecting(_, _) | ClientRebind(_), None) =>
      0xffffffffU
    _ => fail("invalid WAN DHCP destination")
  }
  guard @dhcp.encode_client(self.mac, xid, phase) is Some(payload) else {
    fail("invalid WAN DHCP packet")
  }
  self.udp.send(payload[:], @socket.Addr(@socket.IpAddr::v4(target), 67))
}

///|
/// Drain a bounded number of queued datagrams without blocking the event loop.
/// Empty, foreign and malformed input returns None; I/O failures propagate.
pub fn Transport::receive(
  self : Transport,
  current~ : UInt32? = None,
) -> @dhcp.ClientReply? raise {
  let data = FixedArray::make(1501, b'\x00')
  for _ in 0..<64 {
    let source = FixedArray::make(20, b'\x00')
    let source_len : FixedArray[UInt32] = [20U]
    let n = packet_receive(self.packet, data, 1501UL, 0x40, source, source_len)
    if n < 0L {
      @os_error.check_errno("WAN DHCP receive") catch {
        @os_error.OsError(_, raw_code=11, ..) => return None
        err => raise err
      }
      fail("WAN DHCP receive")
    }
    // PACKET_HOST or PACKET_BROADCAST, never outgoing or other-host traffic.
    if source_len[0] >= 20U &&
      (source[10] == 0 || source[10] == 1) &&
      n > 0L &&
      n <= 1500L &&
      @dhcp.parse_client_ipv4(Bytes::from_array(data[:n.to_int()])[:], current~)
      is Some(reply) {
      return Some(reply)
    }
  }
  None
}
