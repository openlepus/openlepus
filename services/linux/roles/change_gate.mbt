///|
extern "C" fn change_gate_acquire() -> Int32 = "lepus_change_gate_acquire"

///|
/// A cross-process lease held by the actual writer or restart owner. The
/// descriptor is close-on-exec and closing it never removes the lock inode.
struct ChangeLease {
  mut fd : Int32
}

///|
pub(all) enum ChangeLeaseResult {
  Acquired(ChangeLease)
  Busy
  Unavailable
}

///|
pub fn ChangeLease::acquire() -> ChangeLeaseResult {
  match change_gate_acquire() {
    fd if fd >= 0 => Acquired({ fd, })
    -11 => Busy // EAGAIN / EWOULDBLOCK
    _ => Unavailable
  }
}

///|
pub fn ChangeLease::close(self : ChangeLease) -> Unit {
  if self.fd >= 0 {
    ignore(@linux.close_fd(self.fd))
    self.fd = -1
  }
}
