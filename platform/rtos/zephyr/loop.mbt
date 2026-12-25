///|
extern "C" fn now_ms() -> Int64 = "switch_now"

///|
extern "C" fn enter() -> Unit = "switch_enter"

///|
extern "C" fn leave() -> Unit = "switch_leave"

///|
extern "C" fn heap_live() -> Int32 = "heap_live"

///|
extern "C" fn heap_begin() -> Unit = "heap_begin"

///|
extern "C" fn devices_ready() -> Int32 = "devices_ready"

///|
extern "C" fn start_http() -> Int32 = "start_http"

///|
extern "C" fn read_command() -> Int32 = "read_command"

///|
extern "C" fn profile_done(command : Int32) -> Unit = "profile_done"

///|
#borrow(data)
extern "C" fn read_frame(data : FixedArray[Byte], capacity : Int32) -> Int32 = "read_frame"

///|
#borrow(data)
extern "C" fn write_frame(
  port : Int32,
  data : FixedArray[Byte],
  length : Int32,
) -> Int32 = "write_frame"

///|
#borrow(data)
extern "C" fn deliver_local(
  slot : Int32,
  port : Int32,
  data : FixedArray[Byte],
  length : Int32,
) -> Unit = "deliver_local"

///|
#borrow(counts)
extern "C" fn report_frame(
  port : Int32,
  mask : Int32,
  counts : FixedArray[Int32],
) -> Unit = "report_frame"

///|
#borrow(body, name, info)
extern "C" fn http_take(
  body : FixedArray[Byte],
  name : FixedArray[Byte],
  info : FixedArray[UInt32],
) -> Int32 = "http_take"

///|
#borrow(data)
extern "C" fn http_finish(status : Int32, data : FixedArray[Byte]) -> Unit = "http_finish"

///|
let request_info : FixedArray[UInt32] = FixedArray::make(5, 0)

///|
let counters : FixedArray[Int32] = FixedArray::make(25, 0)

///|
fn service_turn() -> Bool {
  enter()
  defer leave()
  switch_tick(now_ms())
  let info = request_info
  if http_take(edit, host_name, info) != 0 {
    let allowed = if info[0] == 0x0a00020fU {
      1
    } else {
      accepts_host(
        info[0],
        info[1].reinterpret_as_int(),
        info[2].reinterpret_as_int(),
      )
    }
    http_finish(
      manage(
        now_ms(),
        allowed,
        info[3].reinterpret_as_int(),
        info[4].reinterpret_as_int(),
      ),
      state,
    )
  }
  let command = read_command()
  if command >= 0 {
    guard profile(command) else { return false }
    lan_sync()
    profile_done(command)
  }
  true
}

///|
fn forward_frame(port : Int32, length : Int32) -> Bool {
  enter()
  defer leave()
  let mask = egress(port, length, now_ms())
  if mask >= 32 {
    deliver_local(mask - 32, port, incoming, length)
    return true
  }
  for p in 1..<=5 {
    if (mask & (1 << (p - 1))) != 0 {
      let n = emit_frame(p)
      guard n > 0 && write_frame(p, outgoing, n) == 0 else { return false }
    }
    for f in 0..<5 {
      counters[(p - 1) * 5 + f] = count(p, f).to_int()
    }
  }
  report_frame(port, mask, counters)
  true
}

///|
/// Only this thread enters MoonBit. Drivers retain their own queued data.
pub fn switch_run() -> Int32 {
  let start = heap_live()
  heap_begin()
  for i in 0..<10000 {
    let n = 1 + (i & 255)
    guard probe(i) == 2 * i + n + (if n == 1 { 1 } else { 0 }) &&
      heap_live() == start else {
      return 1
    }
  }
  guard devices_ready() != 0 else { return 1 }
  recover()
  guard start_http() != 0 else { return 1 }
  while service_turn() {
    let event = read_frame(incoming, incoming.length())
    if event < 0 || (event > 0 && !forward_frame(event >> 16, event & 65535)) {
      return 1
    }
  }
  1
}
