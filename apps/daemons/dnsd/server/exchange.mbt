///|
fn frame(packet : Bytes) -> Bytes raise {
  guard @dns.tcp_frame(packet) is Some(data) else { fail("invalid DNS frame") }
  data
}

///|
/// The length excludes the two-octet prefix. read_exactly retains the next
/// frame on the same stream, including when both arrive in one read.
async fn read_frame(stream : @socket.Tcp) -> Bytes {
  let header = stream.read_exactly(2)
  guard @dns.tcp_length(header[0], header[1]) is Some(size) else {
    fail("short DNS frame")
  }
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
  server : Server,
  attempt : @dns.Attempt,
  read : async () -> Bytes,
) -> @dns.Step {
  let forwarder = server.forwarder
  while forwarder.current(attempt) {
    let reply = read()
    let result = forwarder.receive(attempt, reply, (server.clock)())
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
  let now = (server.clock)()
  guard server.forwarder.remaining_ms(attempt, now) is Some(remaining) else {
    return Ignore
  }
  guard remaining > 0L else { return server.forwarder.timeout(attempt, now) }
  let target = resolver(attempt.resolver, server.listen)
  let result : @dns.Step? = @async.with_timeout_opt(remaining.to_int(), () => {
    server.exchanges.acquire()
    defer server.exchanges.release()
    guard server.forwarder.current(attempt) else { return @dns.Ignore }
    if attempt.tcp {
      let stream = @socket.Tcp::connect(target)
      defer stream.close()
      guard server.forwarder.current(attempt) else { return @dns.Ignore }
      stream.write(frame(attempt.payload))
      receive(server, attempt, () => read_frame(stream))
    } else {
      let socket = @socket.UdpClient(target)
      defer socket.close()
      guard server.forwarder.current(attempt) else { return @dns.Ignore }
      socket.send(attempt.payload)
      receive(server, attempt, () => socket.recv(max_len=@dns.MAX_PACKET))
    }
  })
  match result {
    Some(step) => step
    None => server.forwarder.timeout(attempt, (server.clock)())
  }
}

///|
/// One cancellable task owns the whole question across TCP retries and
/// resolver failover. Each attempt still owns its socket and deadline.
async fn Server::forward(
  self : Server,
  query : @dns.Query,
  tcp : Bool,
) -> Bytes? {
  // An unavailable random ID is a local failure, never a sent query.
  let id = transaction_id().unwrap_or(-1)
  let f = self.forwarder
  let mut step = f.begin(query, tcp, id, (self.clock)())
  if step is Send(_) {
    // Only an interrupted exchange can leave a live attempt to cancel.
    defer (if step is Send(active) { f.cancel(active) })
    @async.with_task_group(group => {
      guard !@async.is_being_cancelled() else { return }
      let task = group.spawn(() => {
        while step is Send(attempt) {
          step = exchange(self, attempt) catch {
            err if @async.is_being_cancelled() => raise err
            _ => f.unavailable(attempt, (self.clock)())
          }
        }
      })
      self.pending.push(task)
      group.add_defer(() => {
        self.pending.retain(other => !physical_equal(other, task))
      })
    })
  }
  if step is Reply(packet) {
    Some(packet)
  } else {
    None
  }
}
