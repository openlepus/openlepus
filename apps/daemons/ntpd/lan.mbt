///|
/// The socket is bound before readiness is published. Every reply re-reads
/// the shared quality snapshot and re-samples the transmit clock, so a step
/// or source replacement between receive and send cannot leak stale time.
async fn serve(server : @socket.UdpServer) -> Unit {
  let limiter = @ntp.Limiter::new()
  for ;; {
    let (packet, peer) = server.recv(max_len=68)
    let received_ns = @linux.realtime_nanoseconds()
    // A retired source must not authorize a reply while the poller sleeps.
    guard read_sources() == active_sources.val else {
      clock_state.val = @ntp.Quality::unsynchronized()
      continue
    }
    let boot_ms = @linux.BootTime.milliseconds()
    guard peer.ip is Ipv4(source) && limiter.allow(source, boot_ms) else {
      continue
    }
    guard @ntp.parse(packet) is Some(asked) else { continue }
    let transmit_ns = @linux.realtime_nanoseconds()
    guard @ntp.Timestamp::from_unix_nanoseconds(received_ns) is Some(received) &&
      @ntp.Timestamp::from_unix_nanoseconds(transmit_ns) is Some(transmit) else {
      continue
    }
    match
      @ntp.answer(
        asked,
        clock_state.val,
        received,
        transmit,
        boot_ms,
        serving=true,
      ) {
      Reply(reply) =>
        server.send(reply.encode(), peer) catch {
          err if @async.is_being_cancelled() => raise err
          _ => ()
        }
      Drop(_) => ()
    }
  }
}
