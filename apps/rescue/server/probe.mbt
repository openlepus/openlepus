///|
/// The firmware pump is the sole owner of this volatile instance.
let service_probe : @probe.Probe = @probe.Probe::new()

///|
fn probe_receive(now : UInt32, word : UInt32) -> UInt32 {
  service_probe.receive_word(now, word)
}

///|
fn probe_tick(now : UInt32) -> UInt32 {
  service_probe.tick_word(now)
}

///|
fn probe_stop() -> Unit {
  service_probe.stop()
}

///|
fn probe_reset() -> Unit {
  service_probe.reset()
}

///|
extern "C" fn bind_probe() -> Int32 = "bind_probe"

///|
extern "C" fn stop_transport() -> Unit = "stop_probe"

///|
extern "C" fn probe_failed() -> Unit = "probe_failed"

///|
extern "C" fn probe_unavailable(service : Int32) -> Unit = "unavailable"

///|
#borrow(data)
extern "C" fn probe_input(data : FixedArray[UInt32]) -> Bool = "probe_input"

///|
extern "C" fn acknowledge(word : UInt32) -> Int32 = "acknowledge"

///|
extern "C" fn probe_timer(word : UInt32) -> Unit = "probe_timer"

///|
let check_probe : Ref[() -> Bool] = Ref(() => true)

///|
fn reset_listener() -> Bool {
  guard bind_probe() == 0 else { return false }
  probe_reset()
  true
}

///|
fn shutdown_probe() -> Unit {
  probe_stop()
  stop_transport()
}

///|
fn init {
  let data = FixedArray::make(2, 0U)
  start_services.val = () => {
    if !reset_listener() || !(check_probe.val)() {
      probe_failed()
      shutdown_probe()
      probe_unavailable(3)
    }
  }
  stop_services.val = shutdown_probe
  after_input.val = () => {
    if probe_input(data) && acknowledge(probe_receive(data[0], data[1])) != 0 {
      probe_reset()
    }
  }
  before_events.val = () => probe_timer(probe_tick(now_ms()))
}
