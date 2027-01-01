///|
fn put_word(data : Array[Byte], value : UInt32) -> Unit {
  data.push((value >> 24).to_byte())
  data.push((value >> 16).to_byte())
  data.push((value >> 8).to_byte())
  data.push(value.to_byte())
}

///|
fn put_parameter(data : Array[Byte], code : Byte, value : UInt32) -> Unit {
  data.push(code)
  data.push(4)
  put_word(data, value)
}

///|
/// RFC 2132 §§3.3 and 9.8. Respect the client's order where possible,
/// emitting the subnet mask before the router if both are requested.
fn parameters(
  data : Array[Byte],
  network : Network,
  requested : Bytes?,
  lease : UInt32?,
  alternate : UInt32?,
  ntp : UInt32?,
) -> Unit {
  let codes = requested.unwrap_or(b"\x01\x03\x06\x3a\x3b").to_array()
  let sent : Array[Byte] = []
  for code in codes {
    if sent.contains(code) {
      continue
    }
    match code {
      1 => put_parameter(data, 1, network.mask)
      3 if network.router != 0U => {
        if codes.contains(1) && !sent.contains(1) {
          put_parameter(data, 1, network.mask)
          sent.push(1)
        }
        put_parameter(data, 3, network.router)
      }
      6 if network.dns != 0U =>
        if alternate is Some(ip) && ip != 0U && ip != network.dns {
          data.append([6, 8])
          put_word(data, network.dns)
          put_word(data, ip)
        } else {
          put_parameter(data, 6, network.dns)
        }
      42 if ntp is Some(ip) && ip != 0U => put_parameter(data, 42, ip)
      // A retransmitted ACK can have too little lifetime left to encode
      // distinct, positive T1 and T2. Leave both to the client in that case.
      58 if lease is Some(seconds) && seconds >= 4U =>
        put_parameter(data, 58, seconds / 2U)
      59 if lease is Some(seconds) && seconds >= 4U =>
        put_parameter(data, 59, (seconds.to_uint64() * 7UL / 8UL).to_uint())
      _ => continue
    }
    sent.push(code)
  }
}

///|
/// RFC 6842 §3 updates the option 61 rules in RFC 2131 table 3. Echo the
/// original bytes even in a NAK and independently of the request list.
fn echo_identifier(data : Array[Byte], id : Bytes) -> Unit {
  let mut i = 0
  while i < id.length() {
    let len = (id.length() - i).min(255)
    data.push(61)
    data.push(len.to_byte())
    for byte in id[i:i + len] {
      data.push(byte)
    }
    i += len
  }
}

///|
/// Encode the lease engine's response to a parsed request. The transport
/// owns delivery on the same link, including unicast before address binding.
pub fn encode(
  network : Network,
  request : Request,
  reply : Reply,
  alternate? : UInt32,
  ntp? : UInt32,
) -> Datagram {
  let nak = reply.kind is Nak
  let ciaddr = if nak { 0U } else { request.ciaddr }
  let assigning = !nak && request.kind != Inform
  let yiaddr = if assigning { reply.yiaddr } else { 0U }
  let kind : Byte = match reply.kind {
    Offer => 2
    Ack => 5
    Nak => 6
  }
  let data : Array[Byte] = [2, 1, 6, 0]
  put_word(data, request.xid)
  data.append([0, 0, if request.broadcast { 0x80 } else { 0 }, 0])
  put_word(data, ciaddr)
  put_word(data, yiaddr)
  put_word(data, 0U)
  put_word(data, 0U)
  for byte in request.chaddr {
    data.push(byte)
  }
  while data.length() < 236 {
    data.push(0)
  }
  data.append([99, 130, 83, 99, 53, 1, kind])
  put_parameter(data, 54, network.server_id)
  if request.client_id is Some(id) {
    echo_identifier(data, id)
  }
  if !nak {
    let lease = if assigning { reply.lease_seconds } else { None }
    if lease is Some(seconds) {
      put_parameter(data, 51, seconds)
    }
    parameters(data, network, request.parameters, lease, alternate, ntp)
  }
  data.push(255)
  while data.length() < 300 {
    data.push(0)
  }
  // RFC 2131 §4.1. A current address takes precedence over the broadcast
  // hint. Direct NAKs are always broadcast, even during renewal.
  let broadcast = nak || (ciaddr == 0U && request.broadcast)
  let address = if broadcast {
    0xffffffffU
  } else if ciaddr != 0U {
    ciaddr
  } else {
    yiaddr
  }
  let mac = if broadcast { b"\xff\xff\xff\xff\xff\xff" } else { request.chaddr }
  { address, port: 68, mac, payload: Bytes::from_array(data[:]), }
}
