///|
extern "C" fn enter() -> Int32 = "openlepus_shell_enter"

///|
extern "C" fn leave() -> Unit = "openlepus_shell_leave"

///|
async fn write(text : String) -> Unit {
  @stdio.stdout.write(@utf8.encode(text)[:])
}

///|
async fn redraw(editor : Editor) -> Unit {
  write("\r\u001b[Klepus> " + editor.line)
  let back = editor.line.length() - editor.cursor
  if back > 0 {
    write("\u001b[\{back}D")
  }
}

///|
pub async fn run() -> Unit {
  load_context()
  guard enter() == 0 else { fail("interactive terminal required") }
  defer leave()
  let editor = Editor::new()
  println("OpenLepus maintenance shell")
  write("lepus> ")
  @async.with_task_group(group => {
    let mut busy = false
    let mut current : @async.Task[Unit]? = None
    for ;; {
      guard @stdio.stdin.read() is Some(bytes) else {
        group.return_immediately()
        return
      }
      for byte in bytes {
        if busy {
          if byte == b'\x03' {
            if current is Some(task) {
              task.cancel()
            }
          }
          continue
        }
        match editor.input(byte) {
          Ignore => ()
          Rejected => {
            println("\nInput exceeds the command grammar or size limit")
            redraw(editor)
          }
          Changed => redraw(editor)
          Cancel => {
            write("^C\n")
            redraw(editor)
          }
          Exit => {
            write("\n")
            group.return_immediately()
            return
          }
          Submit(line) => {
            write("\n")
            if line == "exit" {
              group.return_immediately()
              return
            }
            if line.is_empty() {
              redraw(editor)
              continue
            }
            if line.contains_any(chars=";&|<>$`\\\"'") {
              println("Shell operators and quoting are not supported")
              redraw(editor)
              continue
            }
            // Fixed grammar. No external programs, expansion or shell operators.
            let args = line
              .split(" ")
              .filter(s => !s.is_empty())
              .map(s => s.to_owned())
              .to_array()
            let name = args[0]
            let arguments = args[1:].to_owned()
            busy = true
            current = Some(
              group.spawn(() => {
                let result = @commands.dispatch(name, arguments, (_, _) => false) catch {
                  _ if @async.is_being_cancelled() => Some(0)
                  _ => {
                    println("Diagnostic unavailable")
                    Some(0)
                  }
                }
                match result {
                  None | Some(2) =>
                    println("Unsupported command or invalid arguments")
                  Some(_) => ()
                }
                busy = false
                redraw(editor)
              }),
            )
          }
        }
      }
    }
  })
}

///|
/// Invocation selects functionality and never authenticates the caller.
pub fn requested(args : Array[String], get : (String) -> String?) -> Bool {
  guard get("OPENLEPUS_WAN_CLIENT_ID") is None &&
    get("OPENLEPUS_WAN_INTERFACE") is None else {
    return false
  }
  match args {
    ["/sbin/lepus" | "lepus", "shell"] => true
    [program, ..] => {
      let name = program
        .rev_split_once("/")
        .map(pair => pair.1.to_owned())
        .unwrap_or(program)
      name == "lsh" || name == "-lsh"
    }
    _ => false
  }
}

///|
extern "C" fn login_handoff() -> Int32 = "openlepus_login_handoff"

///|
/// Only the private getty entry may invoke the transitional login handoff.
pub fn login_requested(args : Array[String], get : (String) -> String?) -> Bool {
  get("OPENLEPUS_WAN_CLIENT_ID") is None &&
  get("OPENLEPUS_WAN_INTERFACE") is None &&
  args is ["/bin/lepus-login", "--"]
}

///|
/// Never authenticates: BusyBox login replaces this process on success.
pub fn handoff_login() -> Unit raise {
  let error = login_handoff()
  fail("login handoff failed (errno \{error})")
}
