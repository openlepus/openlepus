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
#export_name("probe_receive")
pub fn probe_receive(now : UInt32, word : UInt32) -> UInt32 {
  let bytes = Bytes::from_array([
    (word >> 24).to_byte(),
    (word >> 16).to_byte(),
    (word >> 8).to_byte(),
    word.to_byte(),
  ])
  probe_reply(service_probe.receive(now, bytes[:]))
}

///|
#export_name("probe_tick")
pub fn probe_tick(now : UInt32) -> UInt32 {
  probe_reply(service_probe.tick(now))
}

///|
#export_name("probe_stop")
pub fn probe_stop() -> Unit {
  service_probe.stop()
}

///|
#export_name("probe_reset")
pub fn probe_reset() -> Unit {
  service_probe.reset()
}
