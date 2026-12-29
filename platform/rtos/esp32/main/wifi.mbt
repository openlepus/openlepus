///|
#borrow(buf)
extern "C" fn wifi_read(port : Int32, buf : FixedArray[Byte]) -> Int32 = "wifi_read"

///|
#borrow(body)
extern "C" fn wifi_write(
  port : Int32,
  ip : UInt32,
  target : Int32,
  body : Bytes,
  size : Int32,
) -> Unit = "wifi_write"

///|
let buf : FixedArray[Byte] = FixedArray::make(1501, 0)

///|
extern "C" fn address() -> UInt32 = "wifi_address"

///|
extern "C" fn mask() -> UInt32 = "wifi_mask"

///|
extern "C" fn stop_overlap() -> Unit = "stop_overlap"

///|
extern "C" fn jitter() -> UInt32 = "esp_random"

///|
let active_ip : Ref[UInt32] = Ref(0U)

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
      wifi_write(5353, 0xe00000fbU, 5353, body, body.length())
    Some(Unicast(body)) => wifi_write(5353, peer, port, body, body.length())
    None => ()
  }
}

///|
let previous_output : Ref[Int32] = Ref(-1)

///|
fn wifi_poll(output : Int32, link : Int32) -> Unit {
  let ms = now()
  let ticks = ms.reinterpret_as_uint64()
  if due.val < 0L {
    metering.val = meter_open()
    due.val = ms
  }
  let switched = output != previous_output.val
  if switched {
    previous_output.val = output
    meter.interrupt()
  }
  if switched || ms >= due.val {
    due.val = ms + 500L
    if @plug.permits(profile(), false, link, 5353) {
      let ip = address()
      if profile() == 3 && @plug.hotspot_overlap(ip, mask()) {
        stop_overlap()
        return
      }
      if ip != active_ip.val {
        active_ip.val = ip
        responder.val = if ip == 0U {
          None
        } else {
          @dns.Mdns::new("plug.local", ip, ticks, jitter())
        }
      }
    }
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
  if responder.val is Some(owner) {
    let service = 5353
    let n = wifi_read(service, buf)
    guard n > 0 else { return }
    let p = Bytes::makei(n + 6, i => buf[i])
    let src = (@packet.pair(p[:], 0).reinterpret_as_uint() << 16) |
      @packet.pair(p[:], 2).reinterpret_as_uint()
    let port = @packet.pair(p[:], 4)

    if port > 0 && local_peer(src, active_ip.val, mask()) {
      send_mdns(owner.receive(p[6:], port, ticks), src, port)
    }
  }
}
