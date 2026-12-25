///|
extern "C" fn seed_destination() -> Unit = "probe_seed_destination"

///|
extern "C" fn transport_clear() -> Bool = "probe_transport_clear"

///|
/// Exercise the actual instance and the only UDP PCB before accepting traffic.
/// The synthetic request reaches neither the wire nor the traffic counters.
fn probe_selfcheck() -> Bool {
  let ack = probe_receive(0U, 0x57523031U)
  seed_destination()
  shutdown_probe()
  guard ack == 0x41433031U &&
    transport_clear() &&
    probe_tick(200U) == 0U &&
    probe_receive(201U, 0x57523031U) == 0U else {
    return false
  }
  reset_listener() && probe_tick(401U) == 0U
}

///|
fn init {
  check_probe.val = probe_selfcheck
}
