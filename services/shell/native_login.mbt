///|
extern "C" fn native_console() -> Int32 = "openlepus_shell_console"

///|
extern "C" fn flush_input() -> Int32 = "openlepus_shell_flush_input"

///|
#borrow(out)
extern "C" fn read_credential(out : Bytes) -> Int32 = "openlepus_shell_credential"

///|
/// A login prompt can otherwise scroll past during concurrent boot logging.
/// Discard the rest of the wake-up read so it cannot become a username.
async fn wait_for_terminal() -> Bool {
  write("\nPress Enter to log in\n")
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
async fn authenticate(record : String) -> Bool {
  let state = @login.Session::new()
  write("login: ")
  for ;; {
    let bytes = match read_with_idle_timeout(() => @stdio.stdin.read(), 60000) {
      Some(Some(bytes)) => bytes
      None | Some(None) => return false
    }
    for byte in bytes {
      match state.feed(byte) {
        Wait => ()
        PasswordPrompt => write("\nPassword: ")
        Check(secret, _) => {
          let verified = @login.verify(secret[:], record)
          write("\n")
          if state.verified(verified, @async.now()) is Accepted {
            return true
          }
          write("Login incorrect\n")
          @async.sleep(2000)
          guard flush_input() == 0 && state.tick(@async.now()) is RetryPrompt else {
            return false
          }
          write("login: ")
        }
        Closed => return false
        RetryPrompt | Accepted => fail("invalid login transition")
      }
    }
  }
  false
}

///|
/// Enter only from PID 1 on the opt-in maintenance console. Neither the
/// executable name nor a terminal provides authentication by itself.
pub async fn native_login() -> Unit {
  guard catalog.val is Some(selected) else { fail("shell catalog unavailable") }
  guard native_console() == 0 else { fail("maintenance console unavailable") }
  guard enter() == 0 else { fail("interactive terminal required") }
  defer leave()
  guard flush_input() == 0 else { fail("maintenance terminal unavailable") }
  let record = Bytes::make(61, 0)
  guard read_credential(record) == 60 else {
    fail("maintenance credential unavailable")
  }
  guard wait_for_terminal() else { return }
  guard authenticate(@utf8.decode(record[:60])) else { return }
  load_context()
  interact(names=(selected.names)(), dispatch=selected.dispatch)
}
