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
  if plan.observe && status == 200 {
    @async.with_timeout(5000, () => (client.write)(wire))
    return @async.any([
      () => ignore((client.read)()),
      () => {
        while true {
          let piece = @async.with_timeout(@protocol.STREAM_IDLE_MS, () => {
            for input = None {
              match session.download(input) {
                Read => continue Some((upstream.read)().unwrap_or(b""))
                Write(piece) => break piece
                End(_) => fail("unexpected event stream end")
              }
            }
          })
          @async.with_timeout(5000, () => (client.write)(piece))
        }
      },
    ])
  }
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
  trace~ : Bool,
  connect : async () -> (Peer, () -> Unit),
  budget~ : Ref[Int32] = observers,
) -> Unit {
  let session = @protocol.Exchange::new()
  let head = @async.with_timeout_opt(@protocol.HEAD_MS, () => {
    for bytes = (client.read)().unwrap_or(b"") {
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
  let plan = match session.authorize(address) {
    Ok(plan) => plan
    Err(reply) => return (client.write)(reply)
  }
  if plan.observe {
    guard @http.StreamPool::Observers.permits(0, budget.val) else {
      return (client.write)(@protocol.refused(503))
    }
    budget.val += 1
  }
  defer (if plan.observe { budget.val -= 1 })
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
