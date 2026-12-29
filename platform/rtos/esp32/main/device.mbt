///|
extern "C" fn take() -> Int32 = "take_event"

///|
extern "C" fn finish(route : Int32, state : Int32) -> Unit = "finish_event"

///|
extern "C" fn now() -> Int64 = "clock_ms"

///|
extern "C" fn gpio(value : Int32) -> Int32 = "relay_write"

///|
extern "C" fn profile() -> Int32 = "profile"

///|
extern "C" fn guest() -> Int32 = "guest"

///|
extern "C" fn start_services() -> Unit = "start_services"

///|
extern "C" fn begin_sample() -> Int32 = "begin_sample"

///|
extern "C" fn begin_pool() -> Unit = "begin_pool"

///|
extern "C" fn end_sample(pool : Int32) -> Unit = "end_sample"

///|
pub fn run_device() -> Unit {
  let mode = profile()
  let lab = guest() == 1
  let client = @plug.permits(mode, lab, 2, 68)
  let servers = @plug.permits(mode, lab, 1, 67) &&
    @plug.permits(mode, lab, 1, 53)
  guard (mode == 0 && client) ||
    (mode == 1 && servers) ||
    ((mode == 2 || mode == 3) &&
      client &&
      servers &&
      @plug.permits(mode, lab, 1, 0) &&
      @plug.permits(mode, lab, 2, 0)) else {
    return
  }
  let mut trial = prepare_trial()
  guard trial >= 2 else { return }
  start_services()
  let mut relay = gpio(0)
  let mut sample_at = 0L
  let mut due = -1L
  while true {
    let event = take()
    poll_network(relay)
    let t = now()
    if due >= 0L && t >= due {
      due = -1L
      relay = gpio(1)
    }
    if t >= sample_at {
      if begin_sample() > 0 {
        let (leases, answers, wan) = service_stats()
        snapshot_hardware(leases, answers, wan)
        begin_pool()
        end_sample(if servers && lease_page() == 16 { 1 } else { 0 })
        sample_at = t + 1000L
      } else {
        sample_at = t + 100L
      }
    }
    if event != 0 {
      let mut op = decode(event, trial)
      match op {
        14 => trial = 3
        5 | 6 => {
          due = -1L
          relay = gpio(op - 5)
        }
        7 => {
          relay = gpio(0)
          due = now() + 1000L
        }
        _ => ()
      }
      if relay < 0 || (op == 6 && relay != 1) {
        op = 503
      }
      respond(op, relay)
      finish(op, relay)
    }
  }
}
