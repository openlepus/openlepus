///|
/// The firmware pump is the sole owner of this volatile instance.
let service_probe : @probe.Probe = @probe.Probe::new()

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
#borrow(data, stamp)
extern "C" fn probe_input(data : Bytes, stamp : FixedArray[UInt32]) -> Bool = "probe_input"

///|
#borrow(data)
extern "C" fn probe_send(data : Bytes, delayed : Bool) -> Bool = "probe_send"

///|
extern "C" fn remember_sender() -> Unit = "probe_accept"

///|
extern "C" fn clear_sender() -> Unit = "probe_clear"

///|
extern "C" fn consumed() -> Unit = "probe_consumed"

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
  let data = Bytes::make(4, 0)
  let stamp = FixedArray::make(1, 0U)
  start_services.val = () => {
    if !reset_listener() || !(check_probe.val)() {
      probe_failed()
      shutdown_probe()
      console("UDP probe unavailable\r\n\u0000")
    }
  }
  stop_services.val = shutdown_probe
  after_input.val = () => {
    if probe_input(data, stamp) {
      if service_probe.receive(stamp[0], data[:]) is Some(ack) {
        if probe_send(ack, false) {
          remember_sender()
        } else {
          probe_reset()
        }
      }
      consumed()
    }
  }
  before_events.val = () => {
    if service_probe.tick(now_ms()) is Some(reply) {
      ignore(probe_send(reply, true))
      clear_sender()
    }
  }
}
