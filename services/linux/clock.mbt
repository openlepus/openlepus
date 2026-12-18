///|
/// BootTime includes suspend, like /proc/uptime. PID 1 uses Monotonic for
/// its local deadlines. Never subtract timestamps from different clocks.
/// Realtime is the wall clock the synchronization owner may step or slew.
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

///|
#borrow(result)
extern "C" fn realtime_now(result : FixedArray[Int64]) -> Int32 = "openlepus_realtime_ns"

///|
extern "C" fn realtime_set(value : Int64) -> Int32 = "openlepus_set_realtime_ns"

///|
extern "C" fn realtime_slew(value : Int64) -> Int32 = "openlepus_slew_microseconds"

///|
pub fn realtime_nanoseconds() -> Int64 raise {
  let sample : FixedArray[Int64] = [0L]
  guard realtime_now(sample) == 0 && sample[0] >= 0L else {
    fail("realtime clock unavailable")
  }
  sample[0]
}

///|
/// The single privileged step. Only the synchronization owner calls it,
/// after deciding that the offset cannot be corrected by slewing.
pub fn set_realtime_nanoseconds(value : Int64) -> Unit raise {
  guard value >= 0L && realtime_set(value) == 0 else {
    fail("clock step rejected")
  }
}

///|
/// Request a one-shot slew. The kernel clamps the offset, so the owner must
/// re-measure instead of assuming one call converges.
pub fn slew_microseconds(value : Int64) -> Unit raise {
  guard realtime_slew(value) == 0 else {
    fail("clock slew rejected")
  }
}
