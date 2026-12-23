///|
fn endpoint(v : StringView) -> (String, Int32)? {
  guard v.rev_split_once(".") is Some((address, p)) && decimal(p, 5) else {
    return None
  }
  let port = @string.parse_int(p, radix=10) catch { _ => return None }
  if port < 1 || port > 65535 {
    return None
  }
  Some((address.to_owned(), port))
}

///|
fn lan(client : String, host : String, port : Int32) -> Bool {
  if host == "127.0.0.1" {
    return client == host
  }
  guard host == "10.42.0.1" &&
    port == 443 &&
    client.has_prefix("10.42.0.") &&
    decimal(client[8:], 3) else {
    return false
  }
  let n = @string.parse_int(client[8:], radix=10) catch { _ => return false }
  n > 1 && n < 255
}

///|
/// Keep only validated fields of the first connection. Never echo packet text.
#export_name("tcp_summary")
pub fn tcp_summary(input : String, port : Int32) -> String {
  if port < 1 || port > 65535 {
    return "no-syn"
  }
  let mut peer = None
  let mut start = 0.0
  let mut established = false
  let mut close = "none"
  let mut sent = 0L
  let mut received = 0L
  let events = []
  let mut more = false
  for line in input.split("\n") {
    guard line.length() <= 512 &&
      line.split_once(" IP ") is Some((stamp, rest)) &&
      stamp.split_once(".") is Some((sec, fraction)) &&
      decimal(sec, 10) &&
      decimal(fraction, 9) &&
      rest.split_once(" > ") is Some((source, tail)) &&
      tail.split_once(": Flags [") is Some((dest, segment)) &&
      segment.split_once("], ") is Some((flags, fields)) &&
      fields.rev_split_once(", length ") is Some((_, len)) &&
      decimal(len, 5) &&
      !flags.is_empty() &&
      flags.length() <= 9 &&
      flags.iter().all(c => "FSRP.UWEe".contains_char(c)) &&
      endpoint(source) is Some((src, sp)) &&
      endpoint(dest) is Some((dst, dp)) else {
      continue
    }
    let size = @string.parse_int(len, radix=10) catch { _ => continue }
    let time = @string.parse_double(stamp) catch { _ => continue }
    let outbound = dp == port
    if size > 65535 || outbound == (sp == port) {
      continue
    }
    let tuple = if outbound { (src, dst, sp) } else { (dst, src, dp) }
    let syn = outbound &&
      flags.contains("S") &&
      !flags.contains_any(chars=".FR")
    if peer is None {
      if !syn || !lan(src, dst, port) {
        continue
      }
      peer = Some(tuple)
      start = time
    }
    if peer != Some(tuple) {
      continue
    }
    if syn && (established || close != "none") {
      break
    }
    if !syn {
      established = true
    }
    let elapsed = @math.floor((time - start) * 1000.0 + 0.5)
    if elapsed < 0.0 || elapsed > 120000.0 {
      continue
    }
    let ms = elapsed.to_int()
    let dir = if outbound {
      sent += size.to_int64()
      "c>s"
    } else {
      received += size.to_int64()
      "s>c"
    }
    if close == "none" && flags.contains_any(chars="FR") {
      let kind = if flags.contains("R") { "R" } else { "F" }
      close = "\{dir}:\{kind}@\{ms}ms"
    }
    if events.length() < 24 {
      events.push("\{ms}:\{dir}:\{flags}/\{size}")
    } else {
      more = true
    }
  }
  if peer is None {
    return "no-syn"
  }
  "first-close=\{close} observed-bytes(c>s/s>c)=\{sent}/\{received} " +
  events.join(" ") +
  (if more { " ..." } else { "" })
}

///|
struct Capture {
  mut active : Bool
  filter : String
}

///|
#export_name("capture")
pub fn capture(dir : String, port : Int32, mode : String) -> Capture {
  let filter = if mode == "" {
    ""
  } else if mode is ("guest" | "both") && port > 0 && port <= 65535 {
    "filter-dump,id=first,netdev=lan,maxlen=96,file=" +
    dir.replace_all(old=",", new=",,") +
    "/first.pcap"
  } else {
    "invalid"
  }
  { filter, active: filter != "" && filter != "invalid", }
}

///|
#export_name("capture_filter")
pub fn capture_filter(c : Capture) -> String {
  c.filter
}

///|
#export_name("finish_capture")
pub fn finish_capture(c : Capture) -> Bool {
  let active = c.active
  c.active = false
  active
}
