///|
#borrow(out)
extern "C" fn klogctl(action : Int32, out : Bytes, capacity : Int32) -> Int32 = "klogctl"

///|
fn kernel_log(out : Bytes) -> Int32 {
  // SYSLOG_ACTION_READ_ALL leaves the ring intact.
  let n = klogctl(3, out, out.length())
  if n < 0 {
    -@linux.last_errno()
  } else {
    n
  }
}

///|
const WINDOW = 262144

///|
/// Only the local maintenance command consumes the original bytes.
pub fn local_kernel_text() -> String raise {
  let out = Bytes::make(WINDOW, 0)
  let count = kernel_log(out)
  guard count >= 0 && count <= WINDOW else {
    fail("kernel log unavailable (errno \{-count})")
  }
  @utf8.decode_lossy(out[:count])
}

///|
/// Linux prefixes messages with a decimal facility and severity. Keep
/// continuation lines and incomplete or malformed prefixes unclassified.
fn severity(line : BytesView) -> Int32? {
  guard line.length() >= 3 && line[0] == b'<' else { return None }
  let mut priority = 0
  for i in 1..<line.length().min(5) {
    let byte = line[i]
    if byte == b'>' && i > 1 && priority <= 191 {
      return Some(priority % 8)
    }
    guard byte >= b'0' && byte <= b'9' else { return None }
    priority = priority * 10 + byte.to_int() - 48
  }
  None
}

///|
fn summarize(out : Bytes, count : Int32) -> @model.KernelSummary {
  if count == -1 || count == -13 {
    return Denied
  }
  guard count >= 0 && count <= WINDOW && count <= out.length() else {
    return Unavailable
  }
  let levels = Array::make(8, 0)
  let mut unknown = 0
  let mut link_up = 0
  let mut link_down = 0
  let mut oom = 0
  let mut io_errors = 0
  let mut start = 0
  for i in 0..<=count {
    if i < count && out[i] != b'\n' {
      continue
    }
    let line = out[start:i]
    start = i + 1
    if line.length() == 0 {
      continue
    }
    match severity(line) {
      Some(level) => levels[level] += 1
      None => unknown += 1
    }
    if line.find(b"Link is Up") is Some(_) {
      link_up += 1
    }
    if line.find(b"Link is Down") is Some(_) {
      link_down += 1
    }
    if line.find(b"Out of memory: Killed process") is Some(_) {
      oom += 1
    }
    if line.find(b"I/O error, dev ") is Some(_) {
      io_errors += 1
    }
  }
  if unknown == 0 && levels.iter().all(n => n == 0) {
    return Empty
  }
  Snapshot({ levels, unknown, link_up, link_down, oom, io_errors, })
}

///|
pub fn kernel_summary() -> @model.KernelSummary {
  let out = Bytes::make(WINDOW, 0)
  summarize(out, kernel_log(out))
}
