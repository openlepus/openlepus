///|
#derive(Debug)
suberror MetricError {
  Missing(String)
  Invalid(String)
  Overflow(String)
}

///|
/// Whole seconds since boot. The controllers use the same clock and rounding
/// as the dashboard sample, without reading hostname or memory counters.
pub async fn uptime_seconds() -> UInt64 {
  parse_uptime(@fs.read_text("/proc/uptime"))
}

///|
/// Read to EOF. Linux reports zero file size for these procfs entries.
pub async fn collect() -> @model.SystemStatus {
  let hostname = @fs.read_text("/proc/sys/kernel/hostname")
  let uptime = @fs.read_text("/proc/uptime")
  let meminfo = @fs.read_text("/proc/meminfo")
  parse(hostname, uptime, meminfo)
}

///|
fn parse(
  hostname : String,
  uptime : String,
  meminfo : String,
) -> @model.SystemStatus raise MetricError {
  let name = hostname.trim_end(chars="\r\n")
  guard !name.is_blank() else { raise Missing("hostname") }
  guard !name.contains_any(chars="\r\n\u0000") else {
    raise Invalid("hostname")
  }
  let uptime_seconds = parse_uptime(uptime)
  let mut total = None
  let mut available = None
  for line in meminfo.split("\n") {
    guard line.split_once(":") is Some((key, value)) else { continue }
    match key {
      "MemTotal" => {
        guard total is None else { raise Invalid("MemTotal") }
        total = Some(parse_bytes("MemTotal", value))
      }
      "MemAvailable" => {
        guard available is None else { raise Invalid("MemAvailable") }
        available = Some(parse_bytes("MemAvailable", value))
      }
      _ => ()
    }
  }
  guard total is Some(memory_total_bytes) else { raise Missing("MemTotal") }
  guard available is Some(memory_available_bytes) else {
    raise Missing("MemAvailable")
  }
  guard memory_available_bytes <= memory_total_bytes else {
    raise Invalid("MemAvailable")
  }
  {
    hostname: name.to_owned(),
    uptime_seconds,
    memory_total_bytes,
    memory_available_bytes,
  }
}

///|
/// Only the first field is uptime. Discard the fractional digits without rounding.
fn parse_uptime(text : String) -> UInt64 raise MetricError {
  guard !text.is_blank() else { raise Missing("uptime") }
  lexmatch text.trim() {
    (re"^[0-9]+" as seconds) + re"(\.[0-9]+)?([ \t]+.*)?$" =>
      @string.parse_uint64(seconds, radix=10) catch {
        _ => raise Overflow("uptime")
      }
    _ => raise Invalid("uptime")
  }
}

///|
/// Linux labels these values kB but counts 1024-byte units.
fn parse_bytes(field : String, value : StringView) -> UInt64 raise MetricError {
  lexmatch value.trim() {
    (re"^[0-9]+" as digits) + re"[ \t]+kB$" => {
      let kib = @string.parse_uint64(digits, radix=10) catch {
        _ => raise Overflow(field)
      }
      guard kib <= @uint64.MAX_VALUE / 1024UL else { raise Overflow(field) }
      kib * 1024UL
    }
    _ => raise Invalid(field)
  }
}
