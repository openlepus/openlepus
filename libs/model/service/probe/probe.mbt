///|
/// Time from an accepted request to its single deferred reply.
pub const DELAY_MS : UInt32 = 200U

///|
priv enum State {
  Stopped
  Idle
  Pending(UInt32, Byte, Byte)
}

///|
/// One volatile slot shared by the Linux and pre-boot service probes.
/// The adapter owns the transport and provides a monotonic millisecond clock.
struct Probe {
  mut state : State
}

///|
pub fn Probe::new() -> Probe {
  { state: Idle, }
}

///|
/// Accept exactly WR and a two-byte nonce. The adapter remembers the sender
/// only when it receives an acknowledgement. All other input leaves the slot
/// and its deadline untouched.
pub fn Probe::receive(
  self : Probe,
  now_ms : UInt32,
  packet : BytesView,
) -> Bytes? {
  guard self.state is Idle && packet is [b'W', b'R', hi, lo] else {
    return None
  }
  self.state = Pending(now_ms, hi, lo)
  Some(Bytes::from_array([b'A', b'C', hi, lo]))
}

///|
/// Poll independently of incoming packets. Unsigned subtraction handles
/// wraparound. Poll within half the clock range so an old tick from a prior
/// run cannot expire a newly accepted request.
pub fn Probe::tick(self : Probe, now_ms : UInt32) -> Bytes? {
  guard self.state is Pending(start, hi, lo) else { return None }
  let elapsed = now_ms - start
  guard reply_due(elapsed) else { return None }
  self.state = Idle
  Some(Bytes::from_array([b'T', b'M', hi, lo]))
}

///|
fn reply_due(
  elapsed : UInt32,
) -> Bool where {
  proof_ensure: result => result == (elapsed >= 200U && elapsed < 0x80000000U),
} {
  elapsed >= DELAY_MS && elapsed < 0x80000000U
}

///|
/// Cancel the pending reply and ignore further input until reset.
pub fn Probe::stop(self : Probe) -> Unit {
  self.state = Stopped
}

///|
/// Start a fresh run, dropping any pending reply.
pub fn Probe::reset(self : Probe) -> Unit {
  self.state = Idle
}
