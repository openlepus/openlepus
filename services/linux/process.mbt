///|
pub(all) enum Signal {
  Reload
  Terminate
  Kill
  User1
  Pause
  Resume
}

///|
/// Linux signal numbers shared by x86-64 and AArch64.
fn Signal::number(self : Signal) -> Int32 {
  match self {
    Reload => 1
    Terminate => 15
    Kill => 9
    User1 => 10
    Pause => 19
    Resume => 18
  }
}

///|
extern "C" fn pidfd(pid : Int32) -> Int32 = "openlepus_pidfd"

///|
extern "C" fn send_signal(fd : Int32, sig : Int32) -> Int32 = "openlepus_send_signal"

///|
pub extern "C" fn process_id() -> Int32 = "getpid"

///|
/// Read the calling thread's errno immediately after a failed libc call,
/// before cleanup, allocation or suspension. Success does not clear errno.
pub extern "C" fn last_errno() -> Int32 = "moonbit_rt_get_errno"

///|
/// Release a raw descriptor exactly once. Do not retry on error.
pub extern "C" fn close_fd(fd : Int32) -> Int32 = "close"

///|
const ESRCH = 3

///|
struct Process {
  mut fd : Int32
}

///|
/// Pin this instance before checking its role. Always defer close, including
/// on cancellation and identity mismatches. A disappeared process yields None.
pub fn Process::open(pid : Int32) -> Process? raise {
  guard pid > 1 else { fail("invalid service PID") }
  let fd = pidfd(pid)
  if fd == -ESRCH {
    return None
  }
  guard fd >= 0 else { fail("pidfd_open errno=\{-fd}") }
  Some({ fd, })
}

///|
pub fn Process::close(self : Process) -> Unit {
  if self.fd >= 0 {
    ignore(close_fd(self.fd))
    self.fd = -1
  }
}

///|
/// False means the instance exited before delivery. Other errors propagate.
pub fn Process::send(self : Process, signal : Signal) -> Bool raise {
  let err = send_signal(self.fd, signal.number())
  if err == ESRCH {
    return false
  }
  guard err == 0 else { fail("pidfd_send_signal errno=\{err}") }
  true
}
