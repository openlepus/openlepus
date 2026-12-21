///|
/// Even with 31 HTTP/1.1 clients and a multiplexed connection, keep
/// concurrent calls below the Manager's 64 handlers.
const MAX_STREAMS = 16

///|
let active : Ref[Int32] = { val: 0, }

///|
priv struct Link {
  live : Ref[Int32]
  conn : @http2.Conn
  address : String
  verify : (String) -> Bool
  connect : async () -> Manager
  writer : @async.Queue[@async.Queue[Unit]]
  mut observers : Int32
  slots : Map[Int32, Slot]
}

///|
/// A stream may be cancelled at any suspension point. Only the connection
/// writer takes frames and drives TLS, including after a stream reset.
async fn Link::flush(self : Link) -> Unit {
  let ack = @async.Queue(kind=Blocking(1))
  self.writer.put(ack)
  ack.get()
}

///|
async fn Link::write(self : Link, io : Peer) -> Unit {
  while true {
    let ack = self.writer.get()
    let out = self.conn.take()
    if !out.is_empty() {
      (io.write)(out)
    }
    ignore(ack.try_put(()))
  }
}

///|
/// A bad length can close a stream in the same codec step that enqueues
/// Request or Trailers. In that case moonhttp has already sent the reset.
fn Link::reset(self : Link, id : Int32, code : Int32) -> Unit raise {
  self.conn.reset(id, code~) catch {
    @http2.Order(_) => ()
    err => raise err
  }
}

///|
fn Slot::release(self : Slot) -> Unit {
  let link = self.link
  link.slots.remove(self.id)
  link.live.val -= 1
  if self.received > self.consumed {
    try {
      link.conn.acknowledge(self.id, self.received - self.consumed)
      // A full queue means the writer already has a pending wakeup.
      ignore(link.writer.try_put(@async.Queue(kind=Blocking(1))))
    } catch {
      _ => ()
    }
  }
}

///|
fn Link::start(
  self : Link,
  group : @async.TaskGroup,
  id : Int32,
  fields : Array[@header.Header],
) -> Unit raise {
  if self.live.val >= 32 || self.slots.length() >= MAX_STREAMS {
    // Only unsubmitted work may be advertised as safe to retry.
    return self.reset(id, @http2.error_refused_stream)
  }
  let s : Slot = {
    link: self,
    id,
    signal: @async.Queue(kind=Blocking(1)),
    task: None,
    input: Receiving,
    started: false,
    pending: @buffer.Buffer(),
    received: 0,
    consumed: 0,
  }
  self.slots[id] = s
  self.live.val += 1
  s.task = Some(
    group.spawn(no_wait=true, allow_failure=true, () => {
      defer s.release()
      s.run(fields) catch {
        err if @async.is_being_cancelled() => raise err
        err =>
          if s.started {
            self.reset(id, @http2.error_cancel)
            self.flush()
          } else if err is RequestTimeout {
            s.reject(408, fields)
          } else if err is @async.TimeoutError {
            s.reject(504, fields)
          } else {
            s.reject(502, fields)
          }
      }
    }),
  )
}

///|
fn Link::dispatch(self : Link, group : @async.TaskGroup) -> Bool raise {
  for ;; {
    match self.conn.next() {
      NeedData => return true
      Closed | GoAway(..) => return false
      Request(stream=id, fields~) => self.start(group, id, fields)
      Data(stream=id, data~) =>
        match self.slots.get(id) {
          Some(s) => {
            s.received += data.length()
            s.pending.write_bytesview(data)
            s.wake()
          }
          None => self.conn.acknowledge(id, data.length())
        }
      End(stream=id) =>
        if self.slots.get(id) is Some(s) {
          s.input = s.input.finish(reject=false)
          s.wake()
        }
      Trailers(stream=id, ..) => {
        if self.slots.get(id) is Some(s) {
          s.cancel()
        }
        self.reset(id, @http2.error_protocol_error)
      }
      Reset(stream=id, ..) => if self.slots.get(id) is Some(s) { s.cancel() }
      WindowUpdated(stream=id, ..) =>
        for k, s in self.slots {
          if id == 0 || k == id {
            s.wake()
          }
        }
      Settings(_) =>
        for _, s in self.slots {
          s.wake()
        }
      _ => ()
    }
  }
}

///|
async fn multiplex(
  io : Peer,
  live : Ref[Int32],
  address : String,
  verify : (String) -> Bool,
  connect : async () -> Manager,
) -> Unit {
  let settings = {
    ..@http2.settings,
    max_concurrent_streams: Some(MAX_STREAMS),
    max_header_list_size: Some(16384),
  }
  let conn = @http2.Conn::new(Server, settings~)
  // One stalled sender can hold at most one 65535 byte stream window.
  // Leave a second window for concurrent work, with credit on consumption.
  conn.widen(0, 65535)
  let link = {
    live,
    conn,
    address,
    verify,
    connect,
    writer: @async.Queue(kind=Blocking(MAX_STREAMS + 2)),
    observers: 0,
    slots: Map([]),
  }
  let clock = @protocol.FrameClock::new(@async.now())
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => link.write(io))
    link.flush()
    while true {
      let left = clock.remaining(@async.now())
      let budget = left.unwrap_or(@protocol.TUNNEL_IDLE_MS)
      guard budget > 0 else { break }
      let input = @async.with_timeout_opt(budget, io.read)
      if input is None && left is None && !link.slots.is_empty() {
        continue
      }
      guard input is Some(Some(bytes)) else { break }
      clock.feed(bytes, @async.now())
      conn.receive(bytes)
      let more = link.dispatch(group) catch {
        @http2.Connection(_, ..) => false
        err => raise err
      }
      link.flush()
      if !more {
        break
      }
    }
  })
}
