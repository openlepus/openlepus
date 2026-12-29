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
extern "C" fn ap_discover() -> UInt32 = "ap_discover"

///|
extern "C" fn meter_open() -> Int32 = "meter_open"

///|
#borrow(out, request)
extern "C" fn exchange(out : FixedArray[Byte], request : Bytes) -> Int32 = "meter_exchange"

///|
extern "C" fn publish(
  enabled : Int32,
  fresh : Int32,
  mv : Int32,
  ma : Int32,
  mw : Int32,
  mwh : Int32,
  discovery : Int32,
) -> Unit = "meter_publish"

///|
let meter : @plug.Meter = @plug.Meter::new()

///|
let serial : FixedArray[Byte] = FixedArray::make(64, 0)

///|
let metering : Ref[Int32] = Ref(0)

///|
let due : Ref[Int64] = Ref(-1L)

///|
let responder : Ref[@dns.Mdns?] = Ref(None)

///|
fn send_mdns(reply : @dns.MdnsReply?, peer : UInt32, port : Int32) -> Unit {
  match reply {
    Some(Multicast(body)) =>
      ap_write(5353, 0xe00000fbU, 5353, body, body.length())
    Some(Unicast(body)) => ap_write(5353, peer, port, body, body.length())
    None => ()
  }
}

///|
let previous_output : Ref[Int32] = Ref(-1)

///|
fn poll_network(output : Int32) -> Unit {
  let ms = now()
  let ticks = ms.reinterpret_as_uint64()
  if due.val < 0L {
    metering.val = meter_open()
    due.val = ms
    if @plug.permits(profile(), false, 1, 5353) {
      responder.val = @dns.Mdns::new(
        "plug.local",
        pool.network.server_id,
        ticks,
        ap_discover(),
      )
    }
  }
  let switched = output != previous_output.val
  if switched {
    previous_output.val = output
    meter.interrupt()
  }
  if switched || ms >= due.val {
    due.val = ms + 500L
    if metering.val == 1 &&
      exchange(serial, b"\x58\xaa") == 23 &&
      !switched &&
      output >= 0 {
      ignore(
        meter.sample(Bytes::makei(23, i => serial[i])[:], ms, on=output == 1),
      )
    }
    publish(
      metering.val,
      if meter.fresh(ms) {
        1
      } else {
        0
      },
      meter.mv,
      meter.ma,
      meter.mw,
      meter.mwh(),
      match responder.val {
        None => 0
        Some(owner) =>
          if owner.conflict() {
            3
          } else if owner.owned() {
            2
          } else {
            1
          }
      },
    )
  }
  if responder.val is Some(owner) {
    send_mdns(owner.tick(ticks), 0U, 0)
  }
  for service in [67, 53, 5353] {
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
    } else if service == 5353 &&
      port > 0 &&
      src >= pool.first &&
      src <= pool.last {
      if responder.val is Some(owner) {
        send_mdns(owner.receive(p[6:], port, ticks), src, port)
      }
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
