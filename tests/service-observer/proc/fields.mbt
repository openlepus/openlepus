///|
pub fn path(pid : Int32, key : String) -> String {
  "/proc/\{pid}/\{key}"
}

///|
pub fn args(raw : Bytes) -> Array[String]? {
  guard raw.strip_suffix(b"\x00") is Some(data) else { return None }
  let s = @utf8.decode(data, ignore_bom=false) catch { _ => return None }
  Some(s.split("\u0000").map(v => v.to_owned()).to_array())
}

///|
/// Exact field label. A missing or malformed value is distinct from zero.
pub fn field(buf : String, key : String) -> Int64 {
  let rest = if buf.has_prefix(key) {
    buf[key.length():]
  } else {
    guard buf.split_once("\n" + key) is Some((_, tail)) else { return -1 }
    tail
  }
  let line = rest
    .split_once("\n")
    .map(p => p.0)
    .unwrap_or(rest)
    .trim_start(chars=" \t")
  let n = line.strip_suffix(" kB").unwrap_or(line)
  guard n.iter().all(c => c is ('0'..<='9')) else { return -1 }
  @string.parse_int64(n, radix=10) catch {
    _ => -1
  }
}

///|
pub fn pss(pid : Int32) -> Int64 {
  guard text(path(pid, "smaps_rollup"), 4096) is Some(buf) else { return -1 }
  field(buf, "Pss:")
}

///|
/// Check all four UID and GID values. Unprivileged workers must have
/// dropped their supplementary groups too.
pub fn credentials(status : String, expected : Int32) -> Bool {
  for key in ["Uid:", "Gid:"] {
    guard status.split_once("\n" + key) is Some((_, rest)) &&
      rest.split_once("\n") is Some((row, _)) else {
      return false
    }
    let values = row.trim().split("\t").to_array()
    guard values.length() == 4 &&
      values.all(v => v.to_owned() == expected.to_string()) else {
      return false
    }
  }
  expected == 0 ||
  (
    status.split_once("\nGroups:") is Some((_, tail)) &&
    tail.split_once("\n") is Some((groups, _)) &&
    groups.trim().is_empty()
  )
}

///|
pub struct Task {
  parent : Int32
  ticks : Int64
  start : Int64
}

///|
/// Field 2 can contain spaces or parentheses. Count utime and stime only.
fn parse_stat(buf : String) -> Task? raise {
  guard buf.rev_split_once(") ") is Some((_, tail)) &&
    tail.split_once(" ") is Some((state, rest)) &&
    state.length() == 1 else {
    fail("missing process state")
  }
  if state is ("Z" | "X" | "x") {
    return None
  }
  // Fields 4 through 22. The remaining fields include unsigned addresses.
  let f = [
    for s in rest.split(" ").take(19) => @string.parse_int64(s, radix=10)
  ]
  guard f.length() == 19 &&
    f[0] >= 0 &&
    f[0] <= 2147483647 &&
    f[10] >= 0 &&
    f[11] >= 0 &&
    f[10] <= @int64.MAX_VALUE - f[11] &&
    f[18] >= 0 else {
    fail("invalid process counters")
  }
  Some({ parent: f[0].to_int(), ticks: f[10] + f[11], start: f[18], })
}

///|
pub fn stat(pid : Int32) -> Task? raise {
  guard text(path(pid, "stat"), 1024) is Some(buf) else { return None }
  parse_stat(buf)
}
