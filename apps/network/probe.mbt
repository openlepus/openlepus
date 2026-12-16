///|
/// Single-NIC verification guests use a private link. Only the lab entry
/// point selects these roles, with no installed system slot.
async fn run_probe(server~ : Bool) -> Unit {
  try {
    let target = @socket.Addr::parse("10.0.2.15:19244")
    // PID 1 may have restarted the peer on the same disposable interface.
    busy(["ip", "addr", "flush", "dev", "eth0"])
    if server {
      address("eth0", "10.0.2.15/24")
      let socket = @socket.UdpServer(target)
      defer socket.close()
      println("probe server ready")
      serve_probe(socket)
    } else {
      let peer = @env.get_env_var("OPENLEPUS_PROBE_PEER")
      guard peer is Some("linux" | "rescue" | "control") else {
        fail("unknown probe peer")
      }
      address("eth0", "10.0.2.20/24")
      @async.with_timeout(25000, () => probe_client(target, peer.unwrap()))
    }
  } catch {
    err if @async.is_being_cancelled() => raise err
    err => println("probe failed \{err}")
  }
  // Preserve the result for the harness. PID 1 must not retry a failed test.
  for ;; {
    @async.sleep(60000)
  }
}

///|
/// Read one extra byte so an oversized request can never look valid. One
/// cancellable receive drives both idle waiting and the monotonic timer.
async fn serve_probe(socket : @socket.UdpServer) -> Unit {
  let core = @probe.Probe::new()
  defer core.stop()
  let mut pending : (@socket.Addr, Int64)? = None
  for ;; {
    let input = if pending is Some((peer, due)) {
      let now = @async.now()
      if core.tick(now.to_uint()) is Some(reply) {
        pending = None
        ignore(probe_reply(socket, peer, reply))
        continue
      }
      @async.with_timeout_opt((due - now).max(1L).to_int(), () => {
        socket.recv(max_len=5)
      })
    } else {
      Some(socket.recv(max_len=5))
    }
    guard input is Some((packet, peer)) else { continue }
    let now = @async.now()
    if core.receive(now.to_uint(), packet) is Some(reply) {
      if probe_reply(socket, peer, reply) {
        pending = Some((peer, now + @probe.DELAY_MS.to_int64()))
      } else {
        core.reset()
      }
    }
    @async.pause()
  }
}

///|
async fn probe_reply(
  socket : @socket.UdpServer,
  peer : @socket.Addr,
  bytes : Bytes,
) -> Bool {
  let sent = @async.with_timeout_opt(500, () => socket.send(bytes, peer)) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
  sent is Some(_)
}
