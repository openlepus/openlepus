///|
/// Wire phase; destination selection and retransmission are the adapter's
/// responsibility. Renewal uses unicast, the other phases use broadcast.
#derive(Eq, Debug)
pub(all) enum ClientWirePhase {
  ClientDiscover
  ClientSelecting(UInt32, UInt32)
  ClientRenew(UInt32)
  ClientRebind(UInt32)
}

///|
/// Encode an Ethernet DHCP request with the same stable identifier on every
/// exchange. Invalid addresses or hardware identities produce no packet.
pub fn encode_client(
  mac : Bytes,
  xid : UInt32,
  phase : ClientWirePhase,
  hostname~ : Bytes = b"",
  lease_seconds? : UInt32,
) -> Bytes? {
  guard valid_client(mac, None, None) else { return None }
  let (kind, ciaddr, broadcast) = match phase {
    ClientDiscover => (1, 0U, true)
    ClientSelecting(address, server) if address != 0U && server != 0U =>
      (3, 0U, true)
    ClientRenew(address) if address != 0U => (3, address, false)
    ClientRebind(address) if address != 0U => (3, address, true)
    _ => return None
  }
  let data : Array[Byte] = [1, 1, 6, 0]
  put_word(data, xid)
  data.append([0, 0, if broadcast { 0x80 } else { 0 }, 0])
  put_word(data, ciaddr)
  for _ in 0..<12 {
    data.push(0)
  }
  for byte in mac {
    data.push(byte)
  }
  for _ in 0..<202 {
    data.push(0)
  }
  data.append([99, 130, 83, 99, 53, 1, kind.to_byte(), 61, 7, 1])
  for byte in mac {
    data.push(byte)
  }
  match phase {
    ClientSelecting(address, server) => {
      put_parameter(data, 50, address)
      put_parameter(data, 54, server)
    }
    _ => ()
  }
  if !hostname.is_empty() {
    guard hostname.length() <= 63 else { return None }
    data.append([12, hostname.length().to_byte()])
    for byte in hostname {
      data.push(byte)
    }
  }
  if lease_seconds is Some(n) {
    put_parameter(data, 51, n)
  }
  // Subnet, routers, DNS, NTP, and lease renewal/rebinding timers.
  data.append([55, 6, 1, 3, 6, 42, 58, 59, 255])
  while data.length() < 300 {
    data.push(0)
  }
  Some(Bytes::from_array(data[:]))
}
