///|
/// A synchronized clock observation. Age uses a boot-time sample so a wall
/// clock step cannot make stale data look fresh. All uncertainty values are
/// in seconds and use the 16.16 wire representation where applicable.
#derive(Eq, Debug)
pub(all) struct Quality {
  leap : Leap
  stratum : Int32
  root_delay : UInt32
  root_dispersion : UInt32
  reference_id : UInt32
  reference : Timestamp
  precision : Int32
  synchronized : Bool
  updated_at_boot_ms : Int64
  error_ns : Int64
}

///|
/// Stop claiming synchronized service after a day without an accepted
/// sample. A router with no qualified drift bound must not serve a stale
/// clock indefinitely.
pub const HOLDOVER_MS : Int64 = 86400000L

///|
/// Reject a clock whose accumulated uncertainty exceeds one second. The
/// value is a policy limit, not a measured accuracy claim.
pub const MAX_DISPERSION : UInt32 = 65536U

///|
pub fn Quality::unsynchronized() -> Quality {
  {
    leap: Unsynchronized,
    stratum: 16,
    root_delay: 0U,
    root_dispersion: 0U,
    reference_id: 0U,
    reference: { seconds: 0U, fraction: 0U, },
    precision: -30,
    synchronized: false,
    updated_at_boot_ms: 0L,
    error_ns: 0L,
  }
}

///|
/// Derive the router's served quality from one accepted upstream reply.
/// A stratum-16 or unsynchronized reply can never authorize service.
pub fn Quality::from_upstream(
  reply : Packet,
  measurement : Measurement,
  server : UInt32,
  now_boot_ms : Int64,
) -> Quality? {
  guard reply.mode == Server &&
    reply.stratum is (1..<=15) &&
    reply.leap != Unsynchronized &&
    reply.root_delay <= 0x7fffffffU &&
    reply.root_dispersion <= MAX_DISPERSION else {
    return None
  }
  let stratum = reply.stratum + 1
  guard stratum <= 15 else { return None }
  let delay = short_seconds(measurement.delay_ns)
  let local_uncertainty = short_seconds(1000000L)
  Some({
    leap: reply.leap,
    stratum,
    root_delay: reply.root_delay + delay.min(0x7fffffffU - reply.root_delay),
    root_dispersion: reply.root_dispersion +
    local_uncertainty.min(0xffffffffU - reply.root_dispersion),
    reference_id: server,
    reference: reply.transmit,
    precision: precision_for(1000000L),
    synchronized: true,
    updated_at_boot_ms: now_boot_ms,
    error_ns: measurement.offset_ns.abs() + measurement.delay_ns / 2L,
  })
}

///|
pub fn Quality::age_ms(self : Quality, now_boot_ms : Int64) -> Int64 {
  if !self.synchronized || now_boot_ms < self.updated_at_boot_ms {
    return 0L
  }
  now_boot_ms - self.updated_at_boot_ms
}

///|
/// Root dispersion grows at the maximum assumed oscillator error of 15 ppm.
fn dispersion_at(self : Quality, now_boot_ms : Int64) -> UInt32 {
  let age = self.age_ms(now_boot_ms)
  let growth = age * 15L * 65536L / 1000000000L
  let value = self.root_dispersion.to_int64() + growth
  if value > 0xffffffffL {
    0xffffffffU
  } else {
    value.reinterpret_as_uint64().to_uint()
  }
}

///|
/// Service requires a synchronized clock, a valid stratum, a leap state
/// that is not unsynchronized, a bounded age and bounded dispersion.
pub fn Quality::serves(self : Quality, now_boot_ms : Int64) -> Bool {
  guard self.synchronized &&
    now_boot_ms >= self.updated_at_boot_ms &&
    self.leap != Unsynchronized &&
    self.stratum is (1..<=15) else {
    return false
  }
  let age = self.age_ms(now_boot_ms)
  age >= 0L &&
  age <= HOLDOVER_MS &&
  self.error_ns >= 0L &&
  self.error_ns <= 1000000000L &&
  dispersion_at(self, now_boot_ms) <= MAX_DISPERSION
}

///|
/// The fields a server copies into a reply. The adapter samples receive and
/// transmit time at the socket boundary; the core never reads a clock.
#derive(Eq, Debug)
pub(all) enum Decision {
  Drop(DropReason)
  Reply(Packet)
}

///|
#derive(Eq, Debug)
pub(all) enum DropReason {
  NotServing
  NotClient
  Unsynchronized
  InvalidTime
}

///|
pub fn answer(
  asked : Packet,
  quality : Quality,
  received : Timestamp,
  transmit : Timestamp,
  now_boot_ms : Int64,
  serving~ : Bool,
) -> Decision {
  guard serving else { return Drop(NotServing) }
  guard asked.mode == Client else { return Drop(NotClient) }
  guard quality.serves(now_boot_ms) else { return Drop(Unsynchronized) }
  guard transmit.unix_nanoseconds() >= received.unix_nanoseconds() &&
    received.unix_nanoseconds() > 0L else {
    return Drop(InvalidTime)
  }
  let poll = asked.poll.max(4).min(17)
  Reply({
    leap: quality.leap,
    version: asked.version,
    mode: Server,
    stratum: quality.stratum,
    poll,
    precision: quality.precision,
    root_delay: quality.root_delay,
    root_dispersion: dispersion_at(quality, now_boot_ms),
    reference_id: quality.reference_id,
    reference: quality.reference,
    origin: asked.transmit,
    receive: received,
    transmit,
  })
}

///|
/// Per-source token bucket. Four replies may burst, then one per second.
/// The table is bounded so a spoofed source set cannot grow memory.
pub struct Limiter {
  entries : Array[(UInt32, Int64, Int32)]
}

///|
pub fn Limiter::new() -> Limiter {
  { entries: [], }
}

///|
pub fn Limiter::allow(self : Limiter, source : UInt32, now_ms : Int64) -> Bool {
  let mut index = -1
  for i, entry in self.entries {
    if entry.0 == source {
      index = i
      break
    }
  }
  if index < 0 {
    if self.entries.length() >= 32 {
      let mut oldest = 0
      for i, entry in self.entries {
        if entry.1 < self.entries[oldest].1 {
          oldest = i
        }
      }
      ignore(self.entries.remove(oldest))
    }
    self.entries.push((source, now_ms, 3))
    return true
  }
  let (ip, last, tokens) = self.entries[index]
  let elapsed = now_ms - last
  let refill = if elapsed > 0L { (elapsed / 1000L).min(4L).to_int() } else { 0 }
  let updated = if elapsed >= 4000L {
    now_ms
  } else {
    last + refill.to_int64() * 1000L
  }
  let available = if tokens + refill > 4 { 4 } else { tokens + refill }
  if available <= 0 {
    self.entries[index] = (ip, updated, 0)
    return false
  }
  self.entries[index] = (ip, updated, available - 1)
  true
}
