///|
/// One HTTP exchange per TLS connection. Only a negotiated WebSocket can
/// forward octets past it. Keep one read and one write in flight per side.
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
async fn Peer::next(self : Peer, http : @http1.Conn) -> @http1.Event {
  for ;; {
    match http.next() {
      NeedData => http.receive((self.read)().unwrap_or(b""))
      event => return event
    }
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
    @async.with_timeout(30000, () => (other.write)(data))
    idle.refresh()
  }
}

///|
/// A viewer can be silent while receiving a live feed. Count progress
/// in either direction and cancel both pumps when either peer disconnects.
async fn tunnel(
  client : Peer,
  server : @http1.Conn,
  upstream : Peer,
  manager : @http1.Conn,
) -> Unit {
  let idle = @async.Timer(60000)
  @async.any([
    () => client.pipe(upstream, server.trailing(), idle),
    () => upstream.pipe(client, manager.trailing(), idle),
    () => idle.wait(),
  ])
}

///|
priv suberror RequestFailure {
  RequestTimeout
  ClientDisconnected(Error)
}

///|
async fn request_body(
  client : Peer,
  server : @http1.Conn,
  upstream : Peer,
  manager : @http1.Conn,
) -> Unit {
  for ;; {
    let event = client.next(server) catch {
      err => raise ClientDisconnected(err)
    }
    match event {
      Data(data) => {
        let piece = manager.send(Data(data))
        // A rejected upload can race a closed manager socket. The reader
        // still owns any response already queued in the other direction.
        (upstream.write)(piece) catch {
          _ => return
        }
      }
      End([]) => {
        manager.send(End([])) |> ignore
        return
      }
      _ => fail("unexpected request framing")
    }
  }
}

///|
/// The manager may reject a busy device or an invalid origin before reading
/// the file. Cancel the body pump as soon as the response head arrives.
/// Allow the manager's 120 s firmware deadline within the browser's 150 s.
async fn first_reply(
  client : Peer,
  server : @http1.Conn,
  upstream : Peer,
  manager : @http1.Conn,
  request : @http1.Request,
  trace~ : Bool,
) -> @http1.Event {
  @async.with_timeout(10000, () => {
    (upstream.write)(manager.send(Request(request)))
    if trace {
      marker("upstream")
    }
  })
  guard request.body is Sized(n) && n > 0 else {
    // Complete the empty request before a WebSocket protocol switch.
    request_body(client, server, upstream, manager)
    return @async.with_timeout(60000, () => upstream.next(manager))
  }
  let upload = request.target == @model.AdminAction::System(Install).path()
  let mut head : @http1.Event = Closed
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      @async.with_timeout(
        if upload {
          130000
        } else {
          10000
        },
        () => request_body(client, server, upstream, manager),
        error=RequestTimeout,
      )
    })
    head = @async.with_timeout(if upload { 150000 } else { 60000 }, () => {
      upstream.next(manager)
    })
  })
  head
}

///|
/// The manager can keep its connection open after the response. Stop at
/// the framed end, including the final chunk, without waiting for TCP EOF.
async fn relay(
  client : Peer,
  server : @http1.Conn,
  upstream : Peer,
  request : @http1.Request,
  trace~ : Bool,
) -> Unit {
  let manager = @http1.Conn::new(Client)
  let head = first_reply(client, server, upstream, manager, request, trace~) catch {
    ClientDisconnected(err) => raise err
    RequestTimeout => return (client.write)(refused(408))
    @async.TimeoutError => return (client.write)(refused(504))
    _ => return (client.write)(refused(502))
  }
  let upgraded = @async.with_timeout(60000, () => {
    match head {
      Informational(reply) if reply.status == 101 => {
        (client.write)(server.send(Informational(protect(reply))))
        true
      }
      Response(reply) => {
        (client.write)(server.send(Response(protect(reply))))
        if trace {
          marker("response status=\{reply.status}")
        }
        for ;; {
          match upstream.next(manager) {
            Data(data) => (client.write)(server.send(Data(data)))
            End(_) => {
              let tail = server.send(End([]))
              if !tail.is_empty() {
                (client.write)(tail)
              }
              break
            }
            _ => fail("unexpected response framing")
          }
        }
        if trace {
          marker("complete status=\{reply.status}")
        }
        false
      }
      _ => {
        (client.write)(refused(502))
        false
      }
    }
  })
  if upgraded {
    tunnel(client, server, upstream, manager)
  }
}

///|
async fn exchange(
  client : Peer,
  address : String,
  verify : (String) -> Bool,
  trace~ : Bool,
  connect : async () -> @socket.Tcp,
) -> Unit {
  let server = @http1.Conn::new(Server)
  let head = @async.with_timeout_opt(10000, () => {
    for ;; {
      let event = server.next() catch { err => return Err(err.status()) }
      match event {
        NeedData => server.receive((client.read)().unwrap_or(b""))
        Request(r) => return Ok(r)
        _ => return Err(400)
      }
    }
  })
  let request = match head {
    Some(Ok(r)) => r
    Some(Err(status)) => return (client.write)(refused(status))
    None => return (client.write)(refused(408))
  }
  let trace = trace && request.verb == "GET" && request.target == "/"
  if trace {
    marker("request")
  }
  let outgoing = match admit(request, address, verify) {
    Ok(r) => r
    Err(status) => return (client.write)(refused(status, target=request.target))
  }
  let socket = @async.with_timeout(3000, connect) catch {
    _ => return (client.write)(refused(502))
  }
  defer socket.close()
  if request.expects {
    (client.write)(@http1.continue_)
  }
  let upstream : Peer = {
    read: () => socket.read(),
    write: data => socket.write(data),
  }
  relay(client, server, upstream, outgoing, trace~)
}
