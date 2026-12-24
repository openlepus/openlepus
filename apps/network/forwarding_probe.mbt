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
  if @env.get_env_var("OPENLEPUS_FORWARDING_RELAY") == Some("1") {
    let first = @fs.read_text("/sys/class/net/eth0/address").trim()
    let second = @fs.read_text("/sys/class/net/eth1/address").trim()
    let (lan, host) = match (first, second) {
      ("52:54:00:00:02:02", "52:54:00:00:03:01") => ("eth0", "eth1")
      ("52:54:00:00:03:01", "52:54:00:00:02:02") => ("eth1", "eth0")
      _ => fail("unexpected forwarding fixture interfaces")
    }
    address(host, "10.0.2.15/24")
    @async.with_task_group(group => {
      group.spawn_bg(() => relay("10.42.0.1"))
      forwarding_measure(lan)
    })
  } else {
    forwarding_measure("eth0")
  }
}

///|
async fn forwarding_measure(lan : String) -> Unit {
  address(lan, "10.42.0.2/24")
  peer_ip(["route", "replace", "default", "via", "10.42.0.1"])
  // These peers start before the router. Avoid measuring a retry of the
  // client's address resolution for the fixed virtual gateway.
  peer_ip([
    "neigh", "replace", "10.42.0.1", "lladdr", "52:54:00:00:02:01", "nud", "permanent",
    "dev", lan,
  ])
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
