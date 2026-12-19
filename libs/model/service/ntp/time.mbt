///|
/// NTP timestamps count seconds from 1900-01-01. Unix counts from 1970.
pub const UNIX_OFFSET_SECONDS : Int64 = 2208988800L

///|
/// A 64-bit NTP timestamp: whole seconds in the current era and a binary
/// fraction. The wire carries both halves in network order.
#derive(Eq, Debug)
pub(all) struct Timestamp {
  seconds : UInt32
  fraction : UInt32
}

///|
/// Convert a Unix nanosecond value into the current NTP era. Dates outside
/// the representable era are rejected instead of being silently truncated.
pub fn Timestamp::from_unix_nanoseconds(value : Int64) -> Timestamp? {
  guard value >= 0L else { return None }
  let seconds = value / 1000000000L
  let remainder = value % 1000000000L
  let ntp = seconds + UNIX_OFFSET_SECONDS
  guard ntp >= 0L && ntp <= 0xffffffffL else { return None }
  Some({
    seconds: ntp.reinterpret_as_uint64().to_uint(),
    fraction: ((remainder << 32) / 1000000000L)
    .reinterpret_as_uint64()
    .to_uint(),
  })
}

///|
/// Reconstruct Unix nanoseconds for the current era. A caller that accepts
/// timestamps near the 2036 wrap must resolve the era before calling this.
pub fn Timestamp::unix_nanoseconds(self : Timestamp) -> Int64 {
  (self.seconds.to_int64() - UNIX_OFFSET_SECONDS) * 1000000000L +
  ((self.fraction.to_int64() * 1000000000L) >> 32)
}

///|
/// Whole Unix seconds, including a truncated fraction.
pub fn Timestamp::unix_seconds(self : Timestamp) -> Int64 {
  self.unix_nanoseconds() / 1000000000L
}

///|
/// A 16.16 fixed-point value in seconds, used by root delay and root
/// dispersion fields.
pub fn short_seconds(nanoseconds : Int64) -> UInt32 {
  guard nanoseconds > 0L else { return 0U }
  let value = (nanoseconds << 16) / 1000000000L
  if value > 0xffffffffL {
    0xffffffffU
  } else {
    value.reinterpret_as_uint64().to_uint()
  }
}

///|
/// Decode a 16.16 fixed-point field into milliseconds.
pub fn short_milliseconds(value : UInt32) -> Int64 {
  (value.to_int64() * 1000L) >> 16
}

///|
/// The precision field is a signed log2 of seconds. Millisecond sampling
/// maps to -10; a coarser value is safer than claiming sub-millisecond
/// accuracy that the runtime cannot provide.
pub fn precision_for(nanoseconds : Int64) -> Int32 {
  guard nanoseconds > 0L else { return -30 }
  let mut unit = 1000000000L
  let mut exponent = 0
  while unit > nanoseconds && exponent > -30 {
    unit /= 2L
    exponent -= 1
  }
  while exponent < 0 && unit * 2L <= nanoseconds {
    unit *= 2L
    exponent += 1
  }
  exponent
}
