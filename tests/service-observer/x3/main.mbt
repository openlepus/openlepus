///|
const IN_OPEN = 0x20

///|
const IN_MOVED_TO = 0x80

///|
extern "C" fn inotify_init(flags : Int32) -> Int32 = "inotify_init1"

///|
#borrow(path)
extern "C" fn add_watch(fd : Int32, path : Bytes, mask : UInt32) -> Int32 = "inotify_add_watch"

///|
extern "C" fn close_fd(fd : Int32) -> Int32 = "close"

///|
fn watch() -> Int32 {
  let fd = inotify_init(0x80000) // IN_CLOEXEC
  guard fd >= 0 else { return -1 }
  let mask = (IN_OPEN | IN_MOVED_TO).reinterpret_as_uint()
  guard add_watch(fd, b"/run\x00", mask) >= 0 else {
    ignore(close_fd(fd))
    return -1
  }
  fd
}

///|
#borrow(path)
extern "C" fn access(path : Bytes, mode : Int32) -> Int32 = "access"

///|
#borrow(buf)
extern "C" fn read(fd : Int32, buf : FixedArray[Byte], size : UInt64) -> Int64 = "read"

///|
#borrow(q, r)
extern "C" fn exchange(
  q : Bytes,
  size : Int32,
  r : FixedArray[Byte],
  cap : Int32,
) -> Int64 = "x3_exchange"

///|
fn[T] die(reason : String) -> T {
  println("X3 error \{reason}")
  @env.exit(2)
}

///|
let question = b"\x05ready\x09openlepus\x04test\x00\x00\x10\x00\x01"

///|
let answer = b"\xc0\x0c\x00\x10\x00\x01\x00\x00\x00\x00\x00\x06\x05wired"

///|
// Check the independent wired fixture exactly. Recursion availability may vary.
fn valid_txt(id : Bytes, packet : Bytes) -> Bool {
  packet is [_, _, 0x84, 0 | 0x80, 0, 1, 0, 1, 0, 0, 0, 0, .. body] &&
  packet[:2] == id[:] &&
  body.equal_to_bytes(question + answer)
}

///|
fn txt() -> Int64 {
  let now = @proc.now()
  let id = Bytes::from_array([(now >> 8).to_byte(), now.to_byte()])
  let q = id + b"\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00" + question
  let r = FixedArray::make(q.length() + answer.length(), b'\x00')
  match exchange(q, q.length(), r, r.length()) {
    -1L => die("local socket")
    -2L => die("TXT timeout")
    -3L => die("TXT size")
    t if valid_txt(id, Bytes::from_array(r[:])) => t
    _ => die("TXT mismatch")
  }
}

///|
priv enum Event {
  Inbox(String, String)
  Active
  Skip
}

///|
// Linux inotify_event on little-endian ARM64. len includes zero padding.
fn event(mask : Int32, name : BytesView) -> Event {
  let action = if (mask & IN_OPEN) != 0 { "open" } else { "submit" }
  if name.has_prefix(b"trial\x00") {
    Inbox("trial", action)
  } else if name.has_prefix(b"confirm\x00") {
    Inbox("confirm", action)
  } else if name.has_prefix(b"active\x00") && (mask & IN_MOVED_TO) != 0 {
    Active
  } else {
    Skip
  }
}

///|
fn published(seq : Int32, at : Int64) -> Unit {
  guard @proc.text("/run/active", 4096) is Some(active) && !active.is_empty() else {
    die("no active state")
  }
  if active.contains("\"deadline\":0") {
    guard @proc.text("/state/settings", 2048) is Some(saved) &&
      !saved.is_empty() &&
      active.contains(saved) else {
      die("saved settings mismatch")
    }
  }
  let read_at = @proc.now()
  let verified = txt()
  system_stats(seq)
  snapshot(seq)
  // Only the isolated static wired fixture is accepted by the host.
  println("X3 active \{seq} \{at} \{read_at} \{verified} \{active}")
}

///|
fn consume(fd : Int32) -> Unit {
  let buf = FixedArray::make(16384, b'\x00')
  let mut seq = 1
  for batch = 1; ; batch = batch + 1 {
    let n = read(fd, buf, buf.length().to_uint64())
    let at = @proc.now()
    guard n > 0 else { die("inotify read") }
    let data = Bytes::from_array(buf[:n.to_int()])
    let mut rest = data[:]
    while !rest.is_empty() {
      guard rest is [i32le(_), i32le(mask), i32le(_), i32le(len), .. body] &&
        len >= 0 &&
        len <= body.length() else {
        die("inotify read")
      }
      guard (mask & 0x4000) == 0 else { die("inotify overflow") }
      match event(mask, body[:len]) {
        Inbox(name, action) => println("X3 \{name} \{action} \{at} \{batch}")
        Active => {
          seq += 1
          published(seq, at)
        }
        Skip => ()
      }
      rest = body[len:]
    }
  }
}

///|
fn main {
  guard @env.args() is ["/x3"] && @env.get_env_var("X3_WINDOW") is Some(window) else {
    @env.exit(2)
  }
  let seconds = @string.parse_int(window, radix=10) catch { _ => @env.exit(2) }
  guard seconds is (1..<=300) else { @env.exit(2) }
  guard @proc.start() == 0 else { die("fork or init") }
  let end = @proc.now() + 20000000L
  while access(b"/run/observations/wired-health\x00", 4) != 0 {
    guard @proc.now() <= end else { die("wired timeout") }
    @proc.sleep_us(50000U)
  }
  @proc.sleep_us(4000000U)
  ignore(txt())
  snapshot(0)
  system_stats(0)
  @proc.sleep_us(seconds.reinterpret_as_uint() * 1000000U)
  system_stats(1)
  snapshot(1)
  let fd = watch()
  guard fd >= 0 else { die("inotify") }
  defer ignore(close_fd(fd))
  println("X3 go \{@proc.now()}")
  consume(fd)
}
