///|
// Reuse the Linux mount adapter for its null options pointer. The three
// strings are borrowed only until mount returns.
#borrow(source, target, kind)
extern "C" fn mount(
  source : Bytes,
  target : Bytes,
  kind : Bytes,
  flags : UInt64,
) -> Int32 = "openlepus_mount"

///|
/// Only PID 1 in a disposable guest may mount procfs to check its kernel marker.
pub fn mount_proc() -> Bool {
  @linux.process_id() == 1 &&
  mount(b"proc\x00", b"/proc\x00", b"proc\x00", 0UL) == 0
}
