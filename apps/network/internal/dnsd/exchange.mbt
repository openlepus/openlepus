///|
fn frame(packet : Bytes) -> Bytes {
  let size = packet.length()
  Bytes::from_array([(size >> 8).to_byte(), size.to_byte()]) + packet
}

///|
/// The length excludes the two-octet prefix. read_exactly retains the next
/// frame on the same stream, including when both arrive in one read.
async fn read_frame(stream : @socket.Tcp) -> Bytes {
  let header = stream.read_exactly(2)
  let size = (header[0].to_int() << 8) | header[1].to_int()
  guard size >= 12 else { fail("short DNS frame") }
  stream.read_exactly(size)
}

///|
/// The controller supplies a numeric IPv4 host and port. Never use system
/// DNS to look up the resolver. A multicast client would be unconnected.
fn resolver(text : String, listen : @socket.Addr) -> @socket.Addr raise {
  let target = @socket.Addr::parse(text)
  guard target.ip is Ipv4(ip) &&
    ip != 0U &&
    ip != 0xffffffffU &&
    !target.ip.is_multicast() &&
    target.port != 0 &&
    target != listen else {
    fail("invalid DNS resolver")
  }
  target
}

///|
/// Mismatched datagrams or responses may precede a matching answer.
/// Neither mismatches nor a partial TCP read extend the absolute deadline.
async fn receive(
  forwarder : @dns.Forwarder,
  attempt : @dns.Attempt,
  read : async () -> Bytes,
) -> @dns.Step {
  while forwarder.current(attempt) {
    let reply = read()
    let result = forwarder.receive(attempt, reply, now_ms())
    if result is (Reply(_) | Send(_)) {
      return result
    }
    @async.pause()
  }
  Ignore
}

///|
/// One fresh connected socket per attempt fixes both endpoints and lets
/// the kernel choose a new ephemeral port. Never share the read task.
async fn exchange(server : Server, attempt : @dns.Attempt) -> @dns.Step {
  let target = resolver(attempt.resolver, server.listen)
  let remaining = attempt.deadline_ms - now_ms()
  guard remaining > 0L else {
    return server.forwarder.timeout(attempt, now_ms())
  }
  let result : @dns.Step? = @async.with_timeout_opt(remaining.to_int(), () => {
    server.exchanges.acquire()
    defer server.exchanges.release()
    guard server.forwarder.current(attempt) else { return @dns.Ignore }
    if attempt.tcp {
      let stream = @socket.Tcp::connect(target)
      defer stream.close()
      guard server.forwarder.current(attempt) else { return @dns.Ignore }
      stream.write(frame(attempt.payload))
      receive(server.forwarder, attempt, () => read_frame(stream))
    } else {
      let socket = @socket.UdpClient(target)
      defer socket.close()
      guard server.forwarder.current(attempt) else { return @dns.Ignore }
      socket.send(attempt.payload)
      receive(server.forwarder, attempt, () => {
        socket.recv(max_len=@dns.MAX_PACKET)
      })
    }
  })
  match result {
    Some(step) => step
    None => server.forwarder.timeout(attempt, now_ms())
  }
}

///|
async fn Server::forward(
  self : Server,
  query : @dns.Query,
  tcp : Bool,
) -> Bytes? {
  // An unavailable random ID is a local failure, never a sent query.
  let id = transaction_id().unwrap_or(-1)
  let f = self.forwarder
  let mut step = f.begin(query, tcp, id, now_ms())
  while step is Send(attempt) {
    // A TCP retry can already be obsolete when the UDP task yields its
    // result. Never let it cancel reads belonging to a newer resolver.
    defer f.cancel(attempt)
    guard f.current(attempt) else { return None }
    // The model released the old entries on replace. Keep the socket
    // permits until the corresponding reads finish their cleanup too.
    for (previous, task) in self.pending {
      if previous.generation != attempt.generation {
        task.cancel()
      }
    }
    @async.with_task_group(group => {
      let task = group.spawn(allow_failure=true, () => exchange(self, attempt))
      self.pending.push((attempt, task))
      defer self.pending.retain(pair => !physical_equal(pair.0, attempt))
      step = task.wait() catch {
        err if @async.is_being_cancelled() => raise err
        _ => f.unavailable(attempt, now_ms())
      }
    })
  }
  if step is Reply(packet) {
    Some(packet)
  } else {
    None
  }
}
