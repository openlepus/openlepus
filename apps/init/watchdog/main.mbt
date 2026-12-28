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
fn checkpoint() -> Int64 {
  let n = command(cmd, cmd.length())
  if n > 0 {
    match cmd[:n] {
      b"supervisor\n" =>
        if stop_observer() {
          println("watchdog lab: supervisor stalled")
        }
      b"init\n" => {
        println("watchdog lab: PID 1 blocked")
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
    println("watchdog lab: cannot start observer")
    return
  }
  @init.run_device(progress=checkpoint)
}
