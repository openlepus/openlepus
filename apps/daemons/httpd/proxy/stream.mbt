///|
/// Each request owns one authenticated Manager channel. No stream task
/// writes to TLS or drains the connection's shared output.
priv struct Manager {
  read : async (Int32) -> Bytes
  write : async (BytesView) -> Unit
  close : () -> Unit
}

///|
priv struct Slot {
  link : Link
  id : Int32
  signal : @async.Queue[Unit]
  mut task : @async.Task[Unit]?
  mut input : @http.Input
  mut started : Bool
  mut session : String?
  pending : @buffer.Buffer
  mut received : Int32
  mut consumed : Int32
}

///|
fn Slot::authorized(self : Slot) -> Bool {
  match self.session {
    Some(cookie) => self.link.sessions.remaining(cookie) > 0
    None => true
  }
}

///|
fn Slot::wake(self : Slot) -> Unit raise {
  ignore(self.signal.try_put(()))
}

///|
fn Slot::cancel(self : Slot) -> Unit {
  self.input = self.input.finish(reject=true)
  if self.task is Some(task) {
    task.cancel()
  }
}

///|
async fn Slot::output(self : Slot, data : Bytes) -> Unit {
  let conn = self.link.conn
  for start = 0; start < data.length(); {
    guard self.authorized() else { fail("session ended") }
    let n = conn.window(self.id).min(16384).min(data.length() - start)
    if n <= 0 {
      self.signal.get()
      continue start
    }
    conn.data(self.id, data[start:start + n])
    self.link.flush()
    continue start + n
  }
}

///|
async fn Slot::finish(self : Slot) -> Unit {
  if self.input is Receiving {
    self.link.reset(self.id, @http2.error_no_error)
  }
  self.link.flush()
}

///|
async fn Slot::reject(
  self : Slot,
  status : Int32,
  fields : Array[@header.Header],
) -> Unit {
  self.link.conn.headers(
    self.id,
    @protocol.http2_rejection(status, fields),
    end=true,
  )
  self.started = true
  self.finish()
}

///|
fn Slot::transfer(self : Slot, call : @protocol.Call) -> @http.Transfer {
  self.input.transfer(
    call.length,
    self.received,
    self.pending.length(),
    upload=call.upload(),
  )
}

///|
/// Only credit DATA after the Manager consumes it. Keep accounting for
/// bytes in flight if the peer rejects the request during a write.
async fn Slot::pump(self : Slot, call : @protocol.Call, peer : Manager) -> Unit {
  for ;; {
    match self.transfer(call) {
      Complete | Abort => return
      Wait => self.signal.get()
      Send(n) => {
        let bytes = self.pending.to_bytes()
        self.pending.reset()
        self.pending.write_bytesview(bytes[n:])
        (peer.write)(bytes[:n]) catch {
          _ => return
        }
        self.consumed += n
        self.link.conn.acknowledge(self.id, n)
        self.link.flush()
      }
    }
  }
}

///|
async fn Slot::forward(
  self : Slot,
  call : @protocol.Call,
  peer : Manager,
) -> @protocol.Answer {
  @async.with_timeout(@protocol.HEAD_MS, () => (peer.write)(call.encode()))
  let mut answer = None
  @async.with_task_group(group => {
    if call.length > 0 {
      group.spawn_bg(no_wait=true, () => {
        @async.with_timeout(
          if call.upload() {
            @protocol.UPLOAD_MS
          } else {
            @protocol.HEAD_MS
          },
          error=RequestTimeout,
          () => self.pump(call, peer),
        )
      })
    }
    let ms = if call.upload() {
      @protocol.INSTALL_REPLY_MS
    } else {
      @protocol.RESPONSE_MS
    }
    answer = Some(
      @async.with_timeout(ms, () => {
        let prefix = (peer.read)(@protocol.PREFIX)
        @protocol.Answer::decode(
          prefix + (peer.read)(@protocol.packet_size(prefix)),
          events=call.kind is Observe,
        )
      }),
    )
  })
  answer.unwrap()
}

///|
async fn Slot::events(self : Slot, peer : Manager, cookie : String) -> Unit {
  while true {
    let remaining = self.link.sessions.remaining(cookie)
    guard remaining > 0 else { break }
    let payload = @async.with_timeout(remaining.min(@protocol.STREAM_IDLE_MS), () => {
      let n = @protocol.event_size((peer.read)(4))
      (peer.read)(n)
    })
    guard self.link.sessions.remaining(cookie) > 0 else { break }
    @async.with_timeout(5000, () => self.output(@protocol.event_data(payload)))
  }
  self.link.conn.end(self.id)
  self.finish()
}

///|
let observers : Ref[Int32] = { val: 0, }

///|
async fn Slot::run(self : Slot, fields : Array[@header.Header]) -> Unit {
  let link = self.link
  if self.input is Refused {
    return
  }
  let (call, expects, cookie) = match
    @protocol.admit_http2(fields, link.address, cookie => {
      link.sessions.remaining(cookie) > 0
    }) {
    Err(n) => return self.reject(n, fields)
    Ok(plan) => plan
  }
  if call.target == @protocol.LOGIN || call.target == @protocol.LOGOUT {
    @async.with_timeout(@protocol.HEAD_MS, error=RequestTimeout, () => {
      while self.input is Receiving && self.received <= call.length {
        self.signal.get()
      }
    })
    guard self.input is Ended && self.received == call.length else {
      return self.reject(400, fields)
    }
    let response = login_reply(
      link.sessions,
      call,
      cookie,
      self.pending.to_bytes(),
    )
    link.conn.headers(self.id, response.http2(), end=response.body.is_empty())
    self.started = true
    if !response.body.is_empty() {
      @async.with_timeout(5000, () => self.output(response.body))
      link.conn.end(self.id)
    }
    return self.finish()
  }
  self.session = Some(cookie)
  let observe = call.kind is Observe
  if observe {
    guard @http.StreamPool::Observers.permits(link.observers, observers.val) else {
      return self.reject(503, fields)
    }
    link.observers += 1
    observers.val += 1
  }
  defer (if observe {
    link.observers -= 1
    observers.val -= 1
  })
  let peer = @async.with_timeout(@protocol.CONNECT_MS, link.connect) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return self.reject(502, fields)
  }
  defer (peer.close)()
  if expects && self.input is Receiving {
    link.conn.headers(self.id, [@header.Header::of(":status", "100")])
    link.flush()
  }
  // The Manager can act on the call before it reads a small body. Buffer
  // these within the settings read deadline and submit exactly once.
  if !call.upload() {
    @async.with_timeout(4000, error=RequestTimeout, () => {
      while self.transfer(call) is Wait {
        self.signal.get()
      }
    })
  }
  if self.input is Refused {
    return
  }
  if self.transfer(call) is Abort {
    return self.reject(400, fields)
  }
  guard link.sessions.remaining(cookie) > 0 else {
    return self.reject(401, fields)
  }
  let head = self.forward(call, peer)
  guard self.authorized() else { return self.reject(401, fields) }
  if observe && head.status == 200 {
    guard head.length == 0 && head.mime == @protocol.EVENT_STREAM else {
      fail("expected event stream")
    }
    link.conn.headers(self.id, head.http2_headers())
    self.started = true
    link.flush()
    return self.events(peer, cookie)
  }
  @async.with_timeout(@protocol.RESPONSE_MS, () => {
    link.conn.headers(self.id, head.http2_headers())
    self.started = true
    link.flush()
    for remaining = head.length; remaining > 0; {
      let n = remaining.min(16384)
      self.output((peer.read)(n))
      continue remaining - n
    }
    link.conn.end(self.id)
    self.finish()
  })
}
