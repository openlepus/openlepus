///|
/// The firmware pump is the sole owner of this volatile instance.
let service_probe : @probe.Probe = @probe.Probe::new()

///|
/// Exchange four bytes by value so neither side retains a borrowed buffer.
/// Zero denotes no reply. AC and TM always have a nonzero prefix.
fn probe_reply(reply : Bytes?) -> UInt32 {
  guard reply is Some([a, b, c, d]) else { return 0U }
  (a.to_uint() << 24) | (b.to_uint() << 16) | (c.to_uint() << 8) | d.to_uint()
}

///|
fn probe_receive(now : UInt32, word : UInt32) -> UInt32 {
  let bytes = Bytes::from_array([
    (word >> 24).to_byte(),
    (word >> 16).to_byte(),
    (word >> 8).to_byte(),
    word.to_byte(),
  ])
  probe_reply(service_probe.receive(now, bytes[:]))
}

///|
fn probe_tick(now : UInt32) -> UInt32 {
  probe_reply(service_probe.tick(now))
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
