///|
/// Multiplex the relay and a packet client onto the same isolated LAN.
/// Only multicast frames and each client's own replies reach that port.
fn switch_lan(
  group : @async.TaskGroup,
  router : @socket.Tcp,
  relay : @socket.Tcp,
  peer : @socket.Tcp,
  clients : Array[Bytes],
  relay_active~ : () -> Bool = () => true,
) -> Unit {
  let lock = @async.Mutex()
  for stream in [peer, relay] {
    group.spawn_bg(no_wait=true, () => {
      while stream.peek() is Some(_) {
        let data = packet(stream)
        lock.acquire()
        defer lock.release()
        frame(router, data)
      }
    })
  }
  group.spawn_bg(no_wait=true, () => {
    while router.peek() is Some(_) {
      let data = packet(router)
      guard data.length() >= 14 else { fail("truncated Ethernet frame") }
      let multicast = (data[0] & 1) != 0
      if relay_active() &&
        (multicast || data[:6] == b"\x52\x54\x00\x00\x02\x02"[:]) {
        frame(relay, data)
      }
      // The raw client shares this link with the browser relay and the
      // simulated station. Demultiplex broadcast DHCP replies by chaddr.
      if multicast &&
        data.length() >= 282 &&
        @lab.u16(data, 12) == 0x800 &&
        data[14] == 0x45 &&
        data[23] == 17 &&
        @lab.u16(data, 34) == 67 &&
        @lab.u16(data, 36) == 68 &&
        !clients.any(mac => data[70:76] == mac[:]) {
        continue
      }
      if multicast || clients.any(mac => data[:6] == mac[:]) {
        frame(peer, data)
      }
    }
  })
}
