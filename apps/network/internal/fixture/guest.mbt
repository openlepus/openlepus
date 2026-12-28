///|
// Match the disposable guest's unrestricted proc mount with NULL options.
#borrow(source, target, kind, data)
extern "C" fn mount(
  source : Bytes,
  target : Bytes,
  kind : Bytes,
  flags : UInt64,
  data : Bytes?,
) -> Int32 = "mount"

///|
/// Only PID 1 in a disposable guest may mount procfs to check its kernel marker.
pub fn mount_proc() -> Bool {
  @linux.process_id() == 1 &&
  mount(b"proc\x00", b"/proc\x00", b"proc\x00", 0UL, None) == 0
}
