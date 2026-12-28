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
extern "C" fn management_start() -> Int32 = "management_start"

///|
extern "C" fn heap_allocated() -> Int32 = "heap_allocated"

///|
extern "C" fn heap_released() -> Int32 = "heap_released"

///|
#borrow(line)
extern "C" fn log_message(line : Bytes) -> Unit = "switch_log"

///|
priv struct FlashFault {
  mut armed : Bool
}

///|
let interrupt_next : FlashFault = { armed: false, }

///|
extern "C" fn read_command() -> Int32 = "read_command"

///|
#borrow(line)
extern "C" fn switch_log(line : FixedArray[Byte]) -> Unit = "switch_log"

///|
// One switch thread. Even 27 full-width unsigned fields and their
// separators fit in 320 bytes, including labels and the terminator.
let report : FixedArray[Byte] = FixedArray::make(320, 0)

///|
fn profile_done(command : Int32) -> Unit {
  report.blit_from_bytes(0, b"P4 profile=", 0, 11)
  report[11] = command.to_byte()
  report[12] = 0
  switch_log(report)
}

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
// The switch lock protects the scratch header. The driver takes a copy
// only after allocating the corresponding receive packet.
let reply_header : FixedArray[Byte] = FixedArray::make(18, 0)

///|
#borrow(data, reply)
extern "C" fn deliver_local(
  slot : Int32,
  port : Int32,
  data : FixedArray[Byte],
  length : Int32,
  header : Int32,
  host : Int32,
  reply : FixedArray[Byte],
) -> Unit = "deliver_local"

///|
fn decimal(pos : Int32, value : UInt32) -> Int32 {
  let mut end = pos + 1
  for n = value; n >= 10U; n = n / 10U {
    end += 1
  }
  let mut n = value
  for i = end - 1; i >= pos; i = i - 1 {
    report[i] = (48U + n % 10U).to_byte()
    n /= 10U
  }
  end
}

///|
fn report_frame(port : Int32, mask : Int32) -> Unit {
  report.blit_from_bytes(0, b"P4 in=", 0, 6)
  let next = decimal(6, port.reinterpret_as_uint())
  report.blit_from_bytes(next, b" mask=", 0, 6)
  let mut pos = decimal(next + 6, mask.reinterpret_as_uint())
  for value in counters {
    report[pos] = b' '
    pos = decimal(pos + 1, value.reinterpret_as_uint())
  }
  report[pos] = 0
  switch_log(report)
}

///|
let lab_header : FixedArray[Byte] = FixedArray::make(7, 0)

///|
#borrow(body, name, lab, info)
extern "C" fn http_take(
  body : FixedArray[Byte],
  name : FixedArray[Byte],
  lab : FixedArray[Byte],
  info : FixedArray[UInt32],
) -> Int32 = "http_take"

///|
#borrow(data)
extern "C" fn http_finish(status : Int32, data : FixedArray[Byte]) -> Unit = "http_finish"

///|
let request_info : FixedArray[UInt32] = FixedArray::make(6, 0)

///|
let counters : FixedArray[Int32] = FixedArray::make(25, 0)

///|
fn service_turn() -> Bool {
  enter()
  defer leave()
  switch_tick(now_ms())
  let info = request_info
  if http_take(edit, host_name, lab_header, info) != 0 {
    let allowed = if info[5] != 3U ||
      info[2] != 6U ||
      Bytes::from_array(lab_header[:6]) != b"switch" {
      0
    } else if info[0] == 0x0a00020fU {
      if info[1] >= 10U && Bytes::from_array(host_name[:10]) == b"127.0.0.1:" {
        1
      } else {
        0
      }
    } else {
      accepts_host(info[0], info[1].reinterpret_as_int())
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
  if command == b'F'.to_int() {
    interrupt_next.armed = true
    log_message(b"P6 interrupt armed\x00")
  } else if command >= 0 {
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
    let header = if incoming[12] == 0x81 &&
      (incoming[14] != 0 || incoming[15] != 0) {
      18
    } else {
      14
    }
    guard length >= header + 16 else { return false }
    for i in 0..<6 {
      reply_header[i] = incoming[i + 6]
    }
    reply_header.blit_from_bytes(6, b"\x02\x00\x00\x00\x07\x01", 0, 6)
    if header == 18 {
      for i in 12..<16 {
        reply_header[i] = incoming[i]
      }
    }
    reply_header[header - 2] = 8
    reply_header[header - 1] = 0
    deliver_local(
      mask - 32,
      port,
      incoming,
      length,
      header,
      incoming[header + 15].to_int(),
      reply_header,
    )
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
  report_frame(port, mask)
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
  guard heap_allocated() == 10000 &&
    heap_released() == 10000 &&
    devices_ready() != 0 else {
    return 1
  }
  recover()
  guard management_start() == 0 else { return 1 }
  log_message(b"P3 ready\x00")
  while service_turn() {
    let event = read_frame(incoming, incoming.length())
    if event < 0 || (event > 0 && !forward_frame(event >> 16, event & 65535)) {
      return 1
    }
  }
  1
}
