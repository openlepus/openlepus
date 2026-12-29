///|
fn local_peer(src : UInt32, ip : UInt32, mask : UInt32) -> Bool {
  if profile() == 3 {
    @plug.station_peer(src, ip, mask)
  } else {
    src >= pool.first && src <= pool.last
  }
}

///|
fn poll_network(output : Int32) -> Unit {
  wifi_poll(output, if profile() == 3 { 2 } else { 1 })
  for service in [67, 53] {
    guard @plug.permits(profile(), false, 1, service) else { continue }
    let n = wifi_read(service, buf)
    guard n > 0 else { continue }
    let p = Bytes::makei(n + 6, i => buf[i])
    let src = (@packet.pair(p[:], 0).reinterpret_as_uint() << 16) |
      @packet.pair(p[:], 2).reinterpret_as_uint()
    let port = @packet.pair(p[:], 4)
    if service == 67 && port == 68 {
      guard lease(src, p[6:], now().reinterpret_as_uint64() / 1000UL)
        is Some(reply) else {
        continue
      }
      let body = reply.ipv4[28:].to_owned()
      wifi_write(
        67,
        if src == 0U {
          0xffffffffU
        } else {
          src
        },
        68,
        body,
        body.length(),
      )
    } else if service == 53 && port > 0 {
      guard resolve(src, p[6:]) is Some(body) else { continue }
      wifi_write(53, src, port, body, body.length())
    }
  }
}

///|
fn wan_status() -> Int32 {
  0
}
