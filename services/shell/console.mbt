///|
extern "C" fn effective_uid() -> UInt32 = "geteuid"

///|
extern "C" fn parent_pid() -> Int32 = "getppid"

///|
extern "C" fn attach_console(kind : Int32) -> Int32 = "openlepus_shell_console"

///|
fn console_kind(names : BytesView) -> Int32 {
  let mut end = names.length()
  while end > 0 && names[end - 1] is (10 | 32) {
    end -= 1
  }
  let mut start = end
  while start > 0 && names[start - 1] != 32 {
    start -= 1
  }
  match names[start:end] {
    b"ttyS0" => 1
    b"ttyAMA0" => 2
    _ => 0
  }
}

///|
fn native_console() -> Int32 {
  guard effective_uid() == 0U && parent_pid() == 1 else { return -1 }
  let names = Bytes::make(127, 0)
  let n = read_bounded(
    b"/sys/devices/virtual/tty/console/active\x00",
    names,
    names.length(),
  )
  guard n > 0 && n < names.length() else { return -1 }
  attach_console(console_kind(names[:n]))
}

///|
extern "C" fn tcflush(fd : Int32, queue : Int32) -> Int32 = "tcflush"

///|
/// Discard the entire wake-up read so boot input cannot become a command.
async fn wait_for_terminal() -> Bool {
  write("\nPress Enter to open the demo shell\n")
  for ;; {
    guard @stdio.stdin.read() is Some(bytes) else { return false }
    for byte in bytes {
      if byte == b'\r' || byte == b'\n' {
        return true
      }
      if byte == b'\x04' {
        return false
      }
    }
  }
  false
}

///|
/// Only PID 1 may attach the opt-in demo shell to a supported console.
async fn open_console() -> Unit {
  guard catalog.val is Some(selected) else { fail("shell catalog unavailable") }
  guard native_console() == 0 else { fail("maintenance console unavailable") }
  guard enter() == 0 else { fail("interactive terminal required") }
  defer leave()
  // Discard pending stdin bytes (TCIFLUSH) before waiting for Enter.
  guard tcflush(0, 0) == 0 else { fail("maintenance terminal unavailable") }
  guard wait_for_terminal() else { return }
  load_context()
  interact(names=(selected.names)(), dispatch=selected.dispatch)
}
