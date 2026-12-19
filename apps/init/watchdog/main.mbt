///|
/// This command is linked only into the disposable watchdog image.
extern "C" fn start_observer() -> Int32 = "watchdog_lab_start"

///|
extern "C" fn checkpoint() -> Int64 = "watchdog_lab_checkpoint"

///|
fn main {
  guard start_observer() == 0 else {
    println("watchdog lab: cannot start observer")
    return
  }
  @init.run_device(progress=checkpoint)
}
