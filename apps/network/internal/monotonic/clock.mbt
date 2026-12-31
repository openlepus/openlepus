///|
/// Elapsed milliseconds on the Linux monotonic clock, excluding suspend.
/// A failed sample cannot establish that a watchdog deadline elapsed.
pub fn now_ms() -> Int64 raise {
  @linux.Monotonic.milliseconds()
}
