///|
#borrow(buf)
extern "C" fn ap_read(port : Int32, buf : FixedArray[Byte]) -> Int32 = "ap_read"

///|
#borrow(body)
extern "C" fn ap_write(
  port : Int32,
  ip : UInt32,
  target : Int32,
  body : Bytes,
  size : Int32,
) -> Unit = "ap_write"

///|
let buf : FixedArray[Byte] = FixedArray::make(1501, 0)

///|
fn poll_network() -> Unit {
  for service in [67, 53] {
    guard @plug.permits(profile(), false, 1, service) else { continue }
    let n = ap_read(service, buf)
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
      ap_write(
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
      ap_write(53, src, port, body, body.length())
    }
  }
}

///|
fn wan_status() -> Int32 {
  0
}
