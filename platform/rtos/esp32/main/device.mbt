///|
extern "C" fn take() -> Int32 = "take_event"

///|
extern "C" fn finish(route : Int32, state : Int32) -> Unit = "finish_event"

///|
extern "C" fn now() -> Int64 = "clock_ms"

///|
extern "C" fn gpio(value : Int32) -> Unit = "mock_write"

///|
extern "C" fn profile() -> Int32 = "profile"

///|
extern "C" fn guest() -> Int32 = "guest"

///|
extern "C" fn start_services() -> Unit = "start_services"

///|
pub fn run_device() -> Unit {
  let mode = profile()
  let lab = guest() == 1
  let client = @plug.permits(mode, lab, 2, 68)
  let servers = @plug.permits(mode, lab, 1, 67) &&
    @plug.permits(mode, lab, 1, 53)
  guard (mode == 0 && client) ||
    (mode == 1 && servers) ||
    (mode == 2 && client && servers && @plug.permits(mode, lab, 1, 0)) else {
    return
  }
  let mut trial = prepare_trial()
  guard trial >= 2 else { return }
  start_services()
  let mut relay = 0
  let mut due = -1L
  gpio(0)
  while true {
    let event = take()
    poll_network()
    let t = now()
    if due >= 0L && t >= due {
      relay = 1
      due = -1L
      gpio(relay)
    }
    if event != 0 {
      let op = decode(event, trial)
      match op {
        14 => trial = 3
        5 | 6 => {
          due = -1L
          relay = op - 5
          gpio(relay)
        }
        7 => {
          relay = 0
          gpio(0)
          due = now() + 1000L
        }
        _ => ()
      }
      respond(op, relay)
      finish(op, relay)
    }
  }
}
