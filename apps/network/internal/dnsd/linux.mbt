///|
/// Linux x86-64 and ARM64 both use two 64-bit longs in struct timespec.
/// CLOCK_BOOTTIME advances across suspend and matches /proc/uptime.
/// Cache lifetimes, deadlines and observation times share that clock.
#borrow(ts)
extern "C" fn clock_gettime(clock : Int32, ts : FixedArray[Int64]) -> Int32 = "clock_gettime"

///|
fn now_ms() -> Int64 raise {
  let ts : FixedArray[Int64] = [0L, 0L]
  guard clock_gettime(7, ts) == 0 && ts[0] >= 0L else {
    fail("boot clock unavailable")
  }
  ts[0] * 1000L + ts[1] / 1000000L
}

///|
#borrow(dst)
extern "C" fn getrandom(
  dst : FixedArray[Byte],
  size : UInt64,
  flags : UInt32,
) -> Int64 = "getrandom"

///|
/// GRND_NONBLOCK keeps local requests independent of early boot entropy.
/// Never use the client ID or a timer as a fallback.
fn transaction_id() -> Int32? {
  let bytes : FixedArray[Byte] = [0, 0]
  guard getrandom(bytes, 2UL, 1U) == 2L else { return None }
  Some((bytes[0].to_int() << 8) | bytes[1].to_int())
}
