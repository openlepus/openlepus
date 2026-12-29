///|
extern "C" fn now() -> Int64 = "clock_ms"

///|
extern "C" fn gpio(value : Int32) -> Int32 = "relay_write"

///|
extern "C" fn profile() -> Int32 = "profile"

///|
extern "C" fn guest() -> Int32 = "guest"

///|
#borrow(owner)
extern "C" fn read_owner(owner : Bytes) -> Int32 = "read_owner"

///|
#borrow(owner)
extern "C" fn clear_owner(owner : Bytes) -> Unit = "clear_owner"

///|
#borrow(owner)
extern "C" fn start_services(owner : Bytes) -> Unit = "start_services"

///|
extern "C" fn report_memory(count : Int32) -> Unit = "report_memory"

///|
pub fn run_device() -> Unit {
  let mode = profile()
  let lab = guest() == 1
  let client = @plug.permits(mode, lab, 2, 68)
  let servers = @plug.permits(mode, lab, 1, 67) &&
    @plug.permits(mode, lab, 1, 53)
  guard (mode == 0 && client) ||
    (mode == 1 && servers) ||
    (
      (mode == 2 || mode == 3) &&
      client &&
      servers &&
      @plug.permits(mode, lab, 1, 0) &&
      @plug.permits(mode, lab, 2, 0)
    ) else {
    return
  }
  let mut trial = prepare_trial()
  guard trial >= 2 else { return }
  // Recovery is already armed. Never expose a first-claim endpoint.
  let owner = Bytes::make(32, 0)
  let status = read_owner(owner)
  guard status == 0 || (status == 1 && @plug.valid_owner(owner)) else {
    clear_owner(owner)
    return
  }
  start_services(owner)
  let mut relay = gpio(0)
  let web = Web::new()
  let mut count = 0
  let mut report = 0L
  let mut due = -1L
  while true {
    let route = web.step(trial)
    poll_network(relay)
    let t = now()
    if due >= 0L && t >= due {
      due = -1L
      relay = gpio(1)
    }
    if t >= report {
      report_memory(count)
      report = t + 2000L
    }
    if route != -1 {
      count += 1
      let mut op = route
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
      web.respond(op, relay, servers)
    }
    web.publish(relay, now())
  }
}
