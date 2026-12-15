///|
/// Public WAN rates use decimal bits per second. The timestamp is measured
/// since device boot. A missing pair of counters has no rate, even at idle.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct WanRate {
  at_ms : UInt64
  interval_ms : UInt64
  download_bps : Double
  upload_bps : Double
}

///|
/// The sampler keeps interface identity and raw counters on the device.
#derive(Eq, Debug)
pub(all) struct WanCounters {
  ifindex : Int32
  at_ms : UInt64
  rx : UInt64
  tx : UInt64
}

///|
/// Convert the public decimal byte counters before doing any arithmetic.
pub fn PortStatus::counters(
  self : PortStatus,
  ifindex~ : Int32,
  at_ms~ : UInt64,
) -> WanCounters? {
  guard ifindex > 0 else { return None }
  Some({ ifindex, at_ms, rx: counter(self.rx), tx: counter(self.tx), }) catch {
    _ => None
  }
}

///|
/// Subtract before converting to Double to preserve small deltas above 2^53.
pub fn WanCounters::since(
  self : WanCounters,
  previous : WanCounters,
  max_ms~ : UInt64,
) -> WanRate? {
  guard self.ifindex == previous.ifindex &&
    self.at_ms > previous.at_ms &&
    self.rx >= previous.rx &&
    self.tx >= previous.tx else {
    return None
  }
  let interval_ms = self.at_ms - previous.at_ms
  guard interval_ms <= max_ms else { return None }
  let bits_per_second = 8.0 * 1000.0 / interval_ms.to_double()
  Some({
    at_ms: self.at_ms,
    interval_ms,
    download_bps: (self.rx - previous.rx).to_double() * bits_per_second,
    upload_bps: (self.tx - previous.tx).to_double() * bits_per_second,
  })
}
