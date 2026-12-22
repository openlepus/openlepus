///|
/// Cache lifetimes, deadlines and observation times share the boot clock.
fn now_ms() -> Int64 raise {
  @linux.BootTime.milliseconds()
}
