///|
/// A single sample. JSON represents every counter as a decimal string.
#derive(Eq, Debug)
pub(all) struct SystemStatus {
  hostname : String
  uptime_seconds : UInt64
  memory_total_bytes : UInt64
  memory_available_bytes : UInt64
}

///|
#derive(Debug)
pub(all) suberror StatusError {
  InvalidResponse
  InvalidCounter
  EmptyHostname
  InconsistentMemory
}

///|
/// Check a whole reading before sending it over HTTP or publishing selected topics.
pub fn SystemStatus::validate(self : SystemStatus) -> Unit raise StatusError {
  guard !self.hostname.trim().is_empty() else { raise EmptyHostname }
  guard self.memory_available_bytes <= self.memory_total_bytes else {
    raise InconsistentMemory
  }
}

///|
/// Encode a checked sample, preserving precision across the browser boundary.
///
/// ```mbt check
/// test {
///   let sample : @model.SystemStatus = {
///     hostname: "demo",
///     uptime_seconds: 0UL,
///     memory_total_bytes: 8589934592UL,
///     memory_available_bytes: 0UL,
///   }
///   assert_eq(@model.decode(sample.encode()).memory_total_bytes, 8589934592UL)
/// }
/// ```
pub fn SystemStatus::encode(self : SystemStatus) -> String raise StatusError {
  self.validate()
  let json : Json = {
    "hostname": Json::string(self.hostname),
    "uptime_seconds": Json::string(self.uptime_seconds.to_string()),
    "memory_total_bytes": Json::string(self.memory_total_bytes.to_string()),
    "memory_available_bytes": Json::string(
      self.memory_available_bytes.to_string(),
    ),
  }
  json.stringify()
}

///|
fn counter(text : String) -> UInt64 raise StatusError {
  // The general UInt64 parser also accepts digit separators.
  guard !text.is_empty() && text.iter().all(c => c.is_ascii_digit()) else {
    raise InvalidCounter
  }
  @string.parse_uint64(text, radix=10) catch {
    _ => raise InvalidCounter
  }
}

///|
/// Decode GET /api/v1/system. Additional fields are ignored.
pub fn decode(text : String) -> SystemStatus raise StatusError {
  let json = @json.parse(text, reject_duplicate_keys=true) catch {
    _ => raise InvalidResponse
  }
  guard json
    is {
      "hostname": String(hostname),
      "uptime_seconds": String(uptime),
      "memory_total_bytes": String(total),
      "memory_available_bytes": String(available),
      ..
    } else {
    raise InvalidResponse
  }
  let sample : SystemStatus = {
    hostname,
    uptime_seconds: counter(uptime),
    memory_total_bytes: counter(total),
    memory_available_bytes: counter(available),
  }
  sample.validate()
  sample
}
