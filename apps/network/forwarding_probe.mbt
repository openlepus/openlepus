///|
const FORWARDING_INTERVAL_MS = 50

///|
fn forwarding_target() -> @socket.Addr raise {
  @socket.Addr(@socket.IpAddr("192.0.2.1"), 9000)
}

///|
/// The upstream replies only to an eight-byte sequence translated to the
/// router's WAN address. Read one extra byte to reject truncated datagrams.
async fn forwarding_reply(
  socket : @socket.UdpServer,
  wan : @socket.IpAddr,
) -> Unit {
  let (packet, peer) = socket.recv(max_len=9)
  if peer.ip == wan && packet.length() == 8 {
    socket.send(packet, peer)
  }
}

///|
async fn forwarding_upstream() -> Unit {
  address("eth0", "192.0.2.1/24")
  let wan = @socket.IpAddr("192.0.2.2")
  let socket = @socket.UdpServer(forwarding_target())
  defer socket.close()
  println("forwarding upstream ready")
  for ;; {
    forwarding_reply(socket, wan)
  }
}

///|
/// The connected unicast socket admits only replies from the chosen upstream
/// address and port. Late replies to earlier requests cannot prove recovery.
async fn forwarding_exchange(
  socket : @socket.UdpClient,
  sequence : UInt64,
) -> Unit {
  let packet = sequence.to_be_bytes()
  socket.send(packet)
  while socket.recv(max_len=9) != packet {
    continue
  }
}

///|
async fn forwarding_client() -> Unit {
  address("eth0", "10.42.0.2/24")
  busy(["ip", "route", "replace", "default", "via", "10.42.0.1"])
  // These peers start before the router. Avoid measuring a retry of the
  // client's address resolution for the fixed virtual gateway.
  busy(["arp", "-i", "eth0", "-s", "10.42.0.1", "52:54:00:00:02:01"])
  let socket = @socket.UdpClient(forwarding_target())
  defer socket.close()
  println("forwarding client ready")
  let mut previous = None
  for sequence = 1UL; ; sequence = sequence + 1UL {
    let next = @async.now() + FORWARDING_INTERVAL_MS.to_int64()
    let result = @async.with_timeout_opt(FORWARDING_INTERVAL_MS, () => {
      forwarding_exchange(socket, sequence)
    }) catch {
      err if @async.is_being_cancelled() => raise err
      // A route can be unreachable while the router is restarting.
      _ => None
    }
    let up = result is Some(_)
    if previous != Some(up) {
      let state = if up { "up" } else { "down" }
      println("forwarding \{state} \{sequence}")
      previous = Some(up)
    }
    let wait = next - @async.now()
    if wait > 0 {
      @async.sleep(wait.to_int())
    }
  }
}
