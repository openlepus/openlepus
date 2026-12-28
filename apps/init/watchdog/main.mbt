///|
/// This command is linked only into the disposable watchdog image.
extern "C" fn start_observer() -> Int32 = "watchdog_lab_start"

///|
#borrow(cmd)
extern "C" fn command(cmd : Bytes, size : Int32) -> Int32 = "watchdog_lab_command"

///|
extern "C" fn stop_observer() -> Bool = "watchdog_lab_stop"

///|
extern "C" fn pause() -> Int32 = "pause"

///|
extern "C" fn drain(last : Int64) -> Int64 = "watchdog_lab_checkpoint"

///|
let cmd : Bytes = Bytes::make(31, 0)

///|
let last : Ref[Int64] = Ref(-1L)

///|
// Keep the fixture marker visible to the production archive isolation check.
#borrow(line)
extern "C" fn puts(line : Bytes) -> Int32 = "puts"

///|
fn checkpoint() -> Int64 {
  let n = command(cmd, cmd.length())
  if n > 0 {
    match cmd[:n] {
      b"supervisor\n" =>
        if stop_observer() {
          ignore(puts(b"watchdog lab: supervisor stalled\x00"))
        }
      b"init\n" => {
        ignore(puts(b"watchdog lab: PID 1 blocked\x00"))
        for ;; {
          ignore(pause())
        }
      }
      _ => ()
    }
  }
  last.val = drain(last.val)
  last.val
}

///|
fn main {
  guard start_observer() == 0 else {
    ignore(puts(b"watchdog lab: cannot start observer\x00"))
    return
  }
  @init.run_device(progress=checkpoint)
}
