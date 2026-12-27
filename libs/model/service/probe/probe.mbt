///|
/// Time from an accepted request to its single deferred reply.
pub const DELAY_MS : UInt32 = 200U

///|
priv enum State {
  Stopped
  Idle
  Pending(UInt32, UInt32)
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
  guard packet is [u32be(word)] else { return None }
  reply_bytes(self.receive_word(now_ms, word))
}

///|
/// The firmware transport exchanges exactly four bytes in network order.
/// Zero is never a valid AC or TM reply and denotes silence.
pub fn Probe::receive_word(
  self : Probe,
  now_ms : UInt32,
  word : UInt32,
) -> UInt32 {
  guard self.state is Idle && word >> 16 == 0x5752U else { return 0U }
  let nonce = word & 0xffffU
  self.state = Pending(now_ms, nonce)
  0x41430000U | nonce
}

///|
fn reply_bytes(word : UInt32) -> Bytes? {
  if word == 0U {
    return None
  }
  Some(
    Bytes::from_array([
      (word >> 24).to_byte(),
      (word >> 16).to_byte(),
      (word >> 8).to_byte(),
      word.to_byte(),
    ]),
  )
}

///|
/// Poll independently of incoming packets. Unsigned subtraction handles
/// wraparound. Poll within half the clock range so an old tick from a prior
/// run cannot expire a newly accepted request.
pub fn Probe::tick(self : Probe, now_ms : UInt32) -> Bytes? {
  reply_bytes(self.tick_word(now_ms))
}

///|
/// Same single slot and silence convention as receive_word.
pub fn Probe::tick_word(self : Probe, now_ms : UInt32) -> UInt32 {
  guard self.state is Pending(start, nonce) else { return 0U }
  let elapsed = now_ms - start
  guard reply_due(elapsed) else { return 0U }
  self.state = Idle
  0x544d0000U | nonce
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
