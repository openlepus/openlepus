///|
#borrow(fd, value)
extern "C" fn set_ip_option(
  fd : @types.Fd,
  level : Int32,
  option : Int32,
  value : Bytes,
  size : UInt32,
) -> Int32 = "setsockopt"

///|
/// Linux accepts IPv4 multicast membership by interface address. Bind the
/// socket to the device as well, so it cannot send or answer on the WAN.
async fn announce_router(listen : @socket.Addr, dev : String) -> Unit {
  guard listen.ip is Ipv4(ip) else { fail("IPv4 LAN required") }
  let group = @socket.Addr::parse("224.0.0.251:5353")
  let udp = @socket.UdpServer(@socket.Addr::parse("0.0.0.0:5353"))
  defer udp.close()
  let name = @utf8.encode(dev + "\u0000")
  guard set_ip_option(
      udp.fd(),
      1,
      25,
      name,
      name.length().reinterpret_as_uint(),
    ) ==
    0 &&
    set_ip_option(udp.fd(), 0, 2, b"\xff\x00\x00\x00", 4U) == 0 else {
    fail("cannot scope mDNS to LAN")
  }
  udp.set_multicast_interface(listen.ip)
  udp.set_multicast_ttl(255)
  udp.set_multicast_loopback(false)
  udp.join_multicast_group(group.ip, interface_addr=listen.ip)
  let start = now_ms().reinterpret_as_uint64()
  guard @dns.Mdns::new("router.local", ip, start, start.to_uint()) is Some(host) else {
    fail("invalid mDNS owner")
  }
  @async.with_task_group(tasks => {
    tasks.spawn_bg(no_wait=true, () => {
      // Stop waking up once both announcements have gone out.
      while host.next_due() is Some(due) {
        let now = now_ms().reinterpret_as_uint64()
        if due > now {
          @async.sleep((due - now).to_int())
        }
        if host.tick(now_ms().reinterpret_as_uint64())
          is Some(Multicast(packet)) {
          udp.send(packet[:], group)
        }
      }
    })
    for ;; {
      let (packet, peer) = udp.recv(max_len=1473)
      guard peer.ip is Ipv4(addr) &&
        addr != 0U &&
        addr != ip &&
        addr < 0xe0000000U else {
        continue
      }
      match
        host.receive(
          packet[:],
          peer.port.to_int(),
          now_ms().reinterpret_as_uint64(),
        ) {
        Some(Multicast(data)) => udp.send(data[:], group)
        Some(Unicast(data)) => udp.send(data[:], peer)
        None => if host.conflict() { fail("router.local already in use") }
      }
    }
  })
}
