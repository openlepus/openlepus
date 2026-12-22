///|
/// One reader and one writer per side of the exchange.
priv struct Peer {
  read : async () -> Bytes?
  write : async (BytesView) -> Unit
}

///|
/// Only the first connection of a traced guest can enable this.
/// A closed diagnostics stream must never abort a dashboard exchange.
async fn marker(stage : String) -> Unit {
  @stdio.stderr.text.write("OLHTTPS stage=\{stage}\n") catch {
    _ => ()
  }
}

///|
async fn Peer::report(
  self : Peer,
  session : @protocol.Exchange,
  failure : @protocol.Failure,
) -> Unit {
  if session.failed(failure) is Some(reply) {
    (self.write)(reply)
  }
}

///|
priv suberror RequestFailure {
  RequestTimeout
  ClientDisconnected(Error)
}

///|
/// A rejected upload can race a closed manager socket. The reader still
/// owns any response already queued in the other direction.
async fn request_body(
  client : Peer,
  upstream : Peer,
  session : @protocol.Exchange,
) -> Unit {
  let mut input = None
  for ;; {
    let step = session.upload(input) catch {
      err => raise ClientDisconnected(err)
    }
    match step {
      Read => {
        let data = (client.read)() catch {
          err => raise ClientDisconnected(err)
        }
        input = Some(data.unwrap_or(b""))
      }
      Write(piece) => {
        (upstream.write)(piece) catch {
          _ => return
        }
        input = None
      }
      End(_) => return
    }
  }
}

///|
/// Stop the body pump as soon as the manager answers. Its reader can
/// finish first, including when the manager rejects a partial upload.
async fn first_reply(
  client : Peer,
  upstream : Peer,
  session : @protocol.Exchange,
  plan : @protocol.Forward,
  trace~ : Bool,
) -> @protocol.ReplyHead {
  @async.with_timeout(@protocol.HEAD_MS, () => {
    (upstream.write)(plan.head)
    if trace {
      marker("upstream")
    }
  })
  let mut head = None
  @async.with_task_group(group => {
    if plan.body_ms is Some(ms) {
      group.spawn_bg(no_wait=true, () => {
        @async.with_timeout(
          ms,
          () => request_body(client, upstream, session),
          error=RequestTimeout,
        )
      })
    }
    @async.with_timeout(plan.reply_ms, () => {
      while head is None {
        head = session.reply((upstream.read)().unwrap_or(b""))
      }
    })
  })
  head.unwrap()
}

///|
async fn relay(
  client : Peer,
  upstream : Peer,
  session : @protocol.Exchange,
  plan : @protocol.Forward,
  trace~ : Bool,
) -> Unit {
  let head = first_reply(client, upstream, session, plan, trace~) catch {
    ClientDisconnected(err) => raise err
    RequestTimeout => return client.report(session, RequestTimeout)
    @async.TimeoutError => return client.report(session, GatewayTimeout)
    err if @async.is_being_cancelled() => raise err
    _ => return client.report(session, GatewayError)
  }
  let { wire, status, } = head
  @async.with_timeout(@protocol.RESPONSE_MS, () => {
    (client.write)(wire)
    if trace {
      marker("response status=\{status}")
    }
    let mut input = None
    for ;; {
      match session.download(input) {
        Read => input = Some((upstream.read)().unwrap_or(b""))
        Write(piece) => {
          (client.write)(piece)
          input = None
        }
        End(tail) => {
          if !tail.is_empty() {
            (client.write)(tail)
          }
          break
        }
      }
    }
    if trace {
      marker("complete status=\{status}")
    }
  })
}

///|
async fn exchange(
  client : Peer,
  address : String,
  sessions : @auth.Sessions,
  trace~ : Bool,
  connect : async () -> (Peer, () -> Unit),
) -> Unit {
  let mut pending = b""
  while true {
    let session = @protocol.Exchange::new()
    run_exchange(client, session, pending, address, sessions, trace~, connect)
    guard session.following() is Some(rest) else { return }
    pending = rest
    // An idle reused connection may close silently. Once the first byte
    // arrives, the next header has its own fixed deadline.
    if pending.is_empty() {
      guard @async.with_timeout_opt(@protocol.HEAD_MS, client.read)
        is Some(Some(bytes)) else {
        return
      }
      pending = bytes
    }
  }
}

///|
async fn run_exchange(
  client : Peer,
  session : @protocol.Exchange,
  pending : Bytes,
  address : String,
  sessions : @auth.Sessions,
  trace~ : Bool,
  connect : async () -> (Peer, () -> Unit),
) -> Unit {
  let head = @async.with_timeout_opt(@protocol.HEAD_MS, () => {
    for bytes = (if pending.is_empty() {
            (client.read)().unwrap_or(b"")
          } else {
            pending
          }) {
      match session.request(bytes) {
        Incomplete => continue (client.read)().unwrap_or(b"")
        Received(home~) => return Ok(home)
        Rejected(reply) => return Err(reply)
      }
    }
  })
  let trace = match head {
    Some(Ok(home)) => trace && home
    Some(Err(reply)) => return (client.write)(reply)
    None => return client.report(session, RequestTimeout)
  }
  if trace {
    marker("request")
  }
  let plan = match
    session.authorize(address, cookie => sessions.remaining(cookie) > 0) {
    Ok(plan) => plan
    Err(reply) => return (client.write)(reply)
  }
  if plan.call.target == @protocol.LOGIN || plan.call.target == @protocol.LOGOUT {
    let body = if plan.call.length == 0 {
      Some(Some(b""))
    } else {
      @async.with_timeout_opt(@protocol.HEAD_MS, () => {
        read_form(client, session)
      })
    }
    guard body is Some(Some(form)) && form.length() == plan.call.length else {
      return client.report(session, RequestTimeout)
    }
    let response = login_reply(sessions, plan.call, plan.cookie, form)
    return @async.with_timeout(@protocol.HEAD_MS, () => {
      if trace {
        marker("response status=\{response.status}")
      }
      (client.write)(response.http1())
      if trace {
        marker("complete status=\{response.status}")
      }
    })
  }
  let (upstream, close) = @async.with_timeout(@protocol.CONNECT_MS, connect) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return client.report(session, GatewayError)
  }
  defer close()
  if plan.interim is Some(reply) {
    (client.write)(reply)
  }
  let authorized : Peer = {
    read: client.read,
    write: bytes => {
      guard sessions.remaining(plan.cookie) > 0 else { fail("session ended") }
      (client.write)(bytes)
    },
  }
  relay(authorized, upstream, session, plan, trace~)
}

///|
async fn read_form(client : Peer, session : @protocol.Exchange) -> Bytes? {
  let body = Buffer(capacity=512)
  let mut input = None
  for ;; {
    match session.upload(input) {
      Read => {
        guard (client.read)() is Some(bytes) else { return None }
        input = Some(bytes)
      }
      Write(bytes) => {
        guard body.length() + bytes.length() <= 512 else { return None }
        body.write_bytesview(bytes)
        input = None
      }
      End(_) => return Some(body.to_bytes())
    }
  }
}
