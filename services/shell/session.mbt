///|
extern "C" fn enter() -> Int32 = "openlepus_shell_enter"

///|
extern "C" fn leave() -> Unit = "openlepus_shell_leave"

///|
async fn write(text : String) -> Unit {
  @stdio.stdout.write(@utf8.encode(text)[:])
}

///|
async fn redraw(editor : Editor, output : async (String) -> Unit) -> Unit {
  output("\r\u001b[Klepus> " + editor.line)
  let back = editor.line.length() - editor.cursor
  if back > 0 {
    output("\u001b[\{back}D")
  }
}

///|
/// End an unattended terminal session without suppressing I/O failures or
/// cancellation. The outer option distinguishes timeout from end-of-file.
async fn read_with_idle_timeout(
  read : async () -> Bytes?,
  timeout_ms : Int32,
) -> Bytes?? {
  @async.with_timeout_opt(timeout_ms, read)
}

///|
async fn interact(
  names~ : Array[String] = [],
  dispatch~ : async (String, Array[String]) -> Int32? = (_, _) => None,
  read~ : async () -> Bytes? = () => @stdio.stdin.read(),
  output~ : async (String) -> Unit = write,
  idle_ms~ : Int32 = 900000,
) -> Unit {
  let editor = Editor::new(names~)
  output("OpenLepus maintenance shell\n")
  output("lepus> ")
  @async.with_task_group(group => {
    let mut busy = false
    let mut current : @async.Task[Unit]? = None
    for ;; {
      let bytes = match read_with_idle_timeout(read, idle_ms) {
        Some(Some(bytes)) => bytes
        None => {
          output("\nSession timed out\n")
          group.return_immediately()
          return
        }
        Some(None) => {
          group.return_immediately()
          return
        }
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
            output("\nInput exceeds the command grammar or size limit\n")
            redraw(editor, output)
          }
          Changed => redraw(editor, output)
          Cancel => {
            output("^C\n")
            redraw(editor, output)
          }
          Exit => {
            output("\n")
            group.return_immediately()
            return
          }
          Submit(line) => {
            output("\n")
            if line == "exit" {
              group.return_immediately()
              return
            }
            if line.is_empty() {
              redraw(editor, output)
              continue
            }
            if line.contains_any(chars=";&|<>$`\\\"'") {
              output("Shell operators and quoting are not supported\n")
              redraw(editor, output)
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
                let result = dispatch(name, arguments) catch {
                  _ if @async.is_being_cancelled() => Some(0)
                  _ => {
                    output("Diagnostic unavailable\n")
                    Some(0)
                  }
                }
                match result {
                  None | Some(2) =>
                    output("Unsupported command or invalid arguments\n")
                  Some(_) => ()
                }
                busy = false
                redraw(editor, output)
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
