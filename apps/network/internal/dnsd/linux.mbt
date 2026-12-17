///|
/// Cache lifetimes, deadlines and observation times share the boot clock.
fn now_ms() -> Int64 raise {
  @linux.BootTime.milliseconds()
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
