///|
extern "C" fn seed_destination(address : UInt64) -> Unit = "probe_seed_destination"

///|
extern "C" fn stop_transport() -> Unit = "stop_probe"

///|
extern "C" fn transport_clear() -> Bool = "probe_transport_clear"

///|
extern "C" fn bind_again(address : UInt64) -> Int32 = "probe_bind_again"

///|
/// Exercise the actual instance and the only UDP PCB before accepting traffic.
/// The borrowed ARM64 EFI address never escapes this synchronous call.
/// The synthetic request reaches neither the wire nor the traffic counters.
#export_name("probe_selfcheck")
pub fn probe_selfcheck(address : UInt64) -> Bool {
  let ack = probe_receive(0U, 0x57523031U)
  seed_destination(address)
  stop_transport()
  guard ack == 0x41433031U &&
    transport_clear() &&
    probe_tick(200U) == 0U &&
    probe_receive(201U, 0x57523031U) == 0U else {
    return false
  }
  bind_again(address) == 0 && probe_tick(401U) == 0U
}
