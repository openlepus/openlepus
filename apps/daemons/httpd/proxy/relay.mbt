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
async fn Peer::pipe(
  self : Peer,
  other : Peer,
  trailing : Bytes,
  idle : @async.Timer,
) -> Unit {
  if !trailing.is_empty() {
    (other.write)(trailing)
  }
  while (self.read)() is Some(data) {
    @async.with_timeout(@protocol.TUNNEL_WRITE_MS, () => (other.write)(data))
    idle.refresh()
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
  match head {
    Upgrade(wire, to_manager~, to_client~) => {
      @async.with_timeout(@protocol.RESPONSE_MS, () => (client.write)(wire))
      // A viewer can be silent while receiving a live feed. Count progress
      // in either direction and cancel both pumps when either peer disconnects.
      let idle = @async.Timer(@protocol.TUNNEL_IDLE_MS)
      @async.any([
        () => client.pipe(upstream, to_manager, idle),
        () => upstream.pipe(client, to_client, idle),
        () => idle.wait(),
      ])
    }
    Response(wire, status~) =>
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
}

///|
async fn exchange(
  client : Peer,
  address : String,
  verify : (String) -> Bool,
  trace~ : Bool,
  connect : async () -> (Peer, () -> Unit),
) -> Unit {
  let mut pending = b""
  while true {
    let session = @protocol.Exchange::new()
    run_exchange(client, session, pending, address, verify, trace~, connect)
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
  verify : (String) -> Bool,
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
  let plan = match session.authorize(address, verify) {
    Ok(plan) => plan
    Err(reply) => return (client.write)(reply)
  }
  let (upstream, close) = @async.with_timeout(@protocol.CONNECT_MS, connect) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return client.report(session, GatewayError)
  }
  defer close()
  if plan.interim is Some(reply) {
    (client.write)(reply)
  }
  relay(client, upstream, session, plan, trace~)
}
