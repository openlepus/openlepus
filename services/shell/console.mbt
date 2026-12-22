///|
extern "C" fn native_console() -> Int32 = "openlepus_shell_console"

///|
extern "C" fn flush_input() -> Int32 = "openlepus_shell_flush_input"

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
  guard flush_input() == 0 else { fail("maintenance terminal unavailable") }
  guard wait_for_terminal() else { return }
  load_context()
  interact(names=(selected.names)(), dispatch=selected.dispatch)
}
