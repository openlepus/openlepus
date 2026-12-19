///|
/// BootTime includes suspend, like /proc/uptime. PID 1 uses Monotonic for
/// its local deadlines. Never subtract timestamps from different clocks.
/// Realtime supplies wall-clock timestamps for NTP observations.
pub(all) enum Clock {
  Monotonic
  Realtime
  BootTime
}

///|
// On Linux x86-64 and ARM64, timespec contains two 64-bit longs.
#borrow(ts)
extern "C" fn clock_gettime(clock : Int32, ts : FixedArray[Int64]) -> Int32 = "clock_gettime"

///|
pub fn Clock::milliseconds(self : Clock) -> Int64 raise {
  self.nanoseconds() / 1000000L
}

///|
pub fn Clock::nanoseconds(self : Clock) -> Int64 raise {
  let id = match self {
    Realtime => 0
    Monotonic => 1
    BootTime => 7
  }
  let ts : FixedArray[Int64] = [0L, 0L]
  guard clock_gettime(id, ts) == 0 && ts[0] >= 0L else {
    fail("clock unavailable")
  }
  ts[0] * 1000000000L + ts[1]
}
