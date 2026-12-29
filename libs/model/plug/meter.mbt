///|
/// One 26 MHz trial board, using its stock calibration divisors.
/// Accumulate twice the integral in mW ms so short samples retain precision.
pub struct Meter {
  mut mv : Int32
  mut ma : Int32
  mut mw : Int32
  mut last : Int64
  mut integral : Int64
}

///|
pub fn Meter::new() -> Meter {
  { mv: 0, ma: 0, mw: 0, last: -1L, integral: 0L, }
}

///|
pub fn Meter::fresh(self : Meter, now : Int64) -> Bool {
  self.last >= 0L && now >= self.last && now - self.last <= 2000L
}

///|
pub fn Meter::mwh(self : Meter) -> Int32 {
  (self.integral / 7200000L).to_int()
}

///|
fn raw(frame : BytesView, i : Int32) -> Int32 {
  frame[i].to_int() +
  (frame[i + 1].to_int() << 8) +
  (frame[i + 2].to_int() << 16)
}

///|
/// Raw power is in counts, with 596 counts per watt on this board.
fn count_load(
  on : Bool,
  magnitude : Int32,
) -> Bool where {
  proof_ensure: result => result == (on && magnitude > 596),
} {
  on && magnitude > 596
}

///|
/// Drop the previous endpoint on a relay transition. The next UART response
/// may still describe the old output, so it cannot start a new interval.
pub fn Meter::interrupt(self : Meter) -> Unit {
  self.last = -1L
  self.ma = 0
  self.mw = 0
}

///|
pub fn Meter::sample(
  self : Meter,
  frame : BytesView,
  now : Int64,
  on~ : Bool,
) -> Bool {
  guard frame.length() == 23 && frame[0] == 0x55 && now >= 0L && now > self.last else {
    return false
  }
  let mut sum = 0x58
  for b in frame {
    sum += b.to_int()
  }
  guard (sum & 255) == 255 else { return false }
  let signed = raw(frame, 10) << 8 >> 8
  let magnitude = if signed < 0 { -signed } else { signed }
  fn milli(value : Int32, scale : Int32) -> Int32 {
    (value.to_int64() * 1000L / scale.to_int64()).to_int()
  }
  let active = count_load(on, magnitude)
  let mw = if active { milli(magnitude, 596) } else { 0 }
  if active && self.mw > 0 && self.fresh(now) {
    self.integral += (self.mw + mw).to_int64() * (now - self.last)
  }
  self.last = now
  self.mw = mw
  self.ma = if active { milli(raw(frame, 1), 251213) } else { 0 }
  self.mv = milli(raw(frame, 4), 15187)
  true
}
