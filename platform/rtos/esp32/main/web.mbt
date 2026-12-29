///|
extern "C" fn accept_client() -> Int32 = "web_accept"

///|
extern "C" fn disconnect(fd : Int32) -> Unit = "web_close"

///|
extern "C" fn wait_io(fd : Int32, writing : Int32) -> Int32 = "web_wait"

///|
#borrow(buf)
extern "C" fn receive(
  fd : Int32,
  buf : Bytes,
  offset : Int32,
  size : Int32,
) -> Int32 = "web_read"

///|
#borrow(buf)
extern "C" fn send_bytes(
  fd : Int32,
  buf : Bytes,
  offset : Int32,
  size : Int32,
) -> Int32 = "web_write"

///|
extern "C" fn send_asset(
  fd : Int32,
  id : Int32,
  offset : Int32,
  size : Int32,
) -> Int32 = "asset_write"

///|
extern "C" fn asset_size(id : Int32) -> Int32 = "asset_size"

///|
extern "C" fn native_size() -> Int32 = "native_size"

///|
#borrow(buf)
extern "C" fn native_copy(buf : Bytes) -> Unit = "native_copy"

///|
#borrow(buf)
extern "C" fn session_copy(buf : Bytes) -> Unit = "session_copy"

///|
fn native_data() -> Bytes {
  let data = Bytes::make(native_size(), 0)
  native_copy(data)
  data
}

///|
fn hardware() -> Bytes {
  let (leases, answers, wan) = service_stats()
  snapshot_hardware(leases, answers, wan)
  native_data()
}

///|
priv enum Phase {
  Listening
  Reading(Bytes)
  Head(Bytes, Output)
  Body(Output)
}

///|
priv enum Output {
  Stream(Bool)
  Data(Bytes)
  Asset(Int32, Int32)
}

///|
fn Output::size(self : Output) -> Int32 {
  match self {
    Stream(_) => 0
    Data(bytes) => bytes.length()
    Asset(_, size) => size
  }
}

///|
priv struct Subscriber {
  fd : Int32
  dashboard : Bool
}

///|
/// One ordinary connection owns the current request or response. A successful
/// stream handshake transfers its descriptor to readers exactly once.
priv struct Web {
  mut fd : Int32
  mut phase : Phase
  mut offset : Int32
  mut deadline : Int64
  readers : Array[Subscriber]
  mut heartbeat : Int64
  mut sample_at : Int64
  mut last : Int32
}

///|
fn Web::new() -> Web {
  {
    fd: -1,
    phase: Listening,
    offset: 0,
    deadline: 0L,
    readers: [],
    heartbeat: 0L,
    sample_at: 0L,
    last: -2,
  }
}

///|
fn Web::release(self : Web) -> Unit {
  if self.fd >= 0 {
    disconnect(self.fd)
  }
  self.fd = -1
  self.phase = Listening
}

///|
fn Web::respond(
  self : Web,
  route : Int32,
  relay : Int32,
  servers : Bool,
) -> Unit {
  self.offset = 0
  if (route == 4 || route == 17) && self.readers.length() >= 2 {
    self.phase = Head(
      b"HTTP/1.1 503 Service Unavailable\r\nRetry-After: 5\r\nConnection: close\r\nContent-Length: 0\r\n\r\n",
      Data(b""),
    )
    return
  }
  let mut op = route
  let output : Output = match route {
    4 | 17 => Stream(route == 17)
    8 => Data(hardware())
    13 | 14 => Data(native_data())
    15 => {
      let token = Bytes::make(32, 0)
      session_copy(token)
      Data(token)
    }
    16 =>
      match lease_page() {
        Some(data) => Data(data)
        None => {
          op = if servers { 503 } else { 404 }
          Data(b"{}")
        }
      }
    3 | 5 | 6 | 7 =>
      Data(if relay == 0 { b"{\"on\":0}" } else { b"{\"on\":1}" })
    _ if compressed(route) => Asset(route, asset_size(route))
    _ => Data(b"{}")
  }
  self.phase = Head(response_head(op, output.size()), output)
}

///|
fn Web::advance(self : Web, n : Int32, size : Int32, t : Int64) -> Unit {
  if n < 0 {
    self.release()
    return
  }
  guard n > 0 else { return }
  self.offset += n
  self.deadline = t + 2000L
  guard self.offset == size else { return }
  match self.phase {
    Head(_, Stream(dashboard)) => {
      self.readers.push({ fd: self.fd, dashboard, })
      self.fd = -1
      self.heartbeat = 0L
      if dashboard {
        self.sample_at = 0L
      }
      self.release()
    }
    Head(_, output) if output.size() > 0 => {
      self.offset = 0
      self.phase = Body(output)
    }
    _ => self.release()
  }
}

///|
/// Wait at most one RTOS tick. A partial header has an absolute deadline.
/// A slow download gets at most one bounded write per turn.
fn Web::step(self : Web, trial : Int32) -> Int32 {
  let ready = wait_io(
    self.fd,
    match self.phase {
      Listening | Reading(_) => 0
      _ => 1
    },
  )
  let t = now()
  if ready < 0 || (self.fd >= 0 && t >= self.deadline) {
    self.release()
    return -1
  }
  guard ready > 0 else { return -1 }
  match self.phase {
    Listening => {
      self.fd = accept_client()
      if self.fd >= 0 {
        self.phase = Reading(Bytes::make(1536, 0))
        self.deadline = t + 2000L
        self.offset = 0
      }
    }
    Reading(buf) => {
      let n = receive(self.fd, buf, self.offset, buf.length() - self.offset)
      if n < 0 {
        self.release()
      } else if n > 0 {
        self.offset += n
        let route = decode(buf[:self.offset], trial)
        if route != -1 {
          self.deadline = t + 2000L
          return route
        }
        if self.offset == buf.length() {
          self.release()
        }
      }
    }
    Head(data, _) | Body(Data(data)) => {
      let n = send_bytes(
        self.fd,
        data,
        self.offset,
        data.length() - self.offset,
      )
      self.advance(n, data.length(), t)
    }
    Body(Asset(id, size)) => {
      let n = send_asset(
        self.fd,
        id,
        self.offset,
        (size - self.offset).min(4096),
      )
      self.advance(n, size, t)
    }
    Body(Stream(_)) => self.release()
  }
  -1
}

///|
fn push(fd : Int32, data : Bytes) -> Bool {
  send_bytes(fd, data, 0, data.length()) == data.length()
}

///|
/// No per-reader queue. Partial SSE records cannot be resumed on reconnect.
fn Web::publish(self : Web, relay : Int32, t : Int64) -> Unit {
  guard !self.readers.is_empty() else { return }
  let sample = if t >= self.sample_at && self.readers.any(r => r.dashboard) {
    self.sample_at = t + 1000L
    let hw = hardware()
    let pool = lease_page().unwrap_or(b"null")
    let frame = @buffer.Buffer(capacity=hw.length() + pool.length() + 32)
    frame.write_bytesview(b"data: {\"hardware\":")
    frame.write_bytesview(hw[:])
    frame.write_bytesview(b",\"pool\":")
    frame.write_bytesview(pool[:])
    frame.write_bytesview(b"}\n\n")
    frame.to_bytes()
  } else {
    b""
  }
  guard relay != self.last || t >= self.heartbeat || sample.length() > 0 else {
    return
  }
  self.last = relay
  self.heartbeat = t + 1000L
  let state = match relay {
    0 => b"retry: 1000\ndata: {\"on\":0}\n\n"
    1 => b"retry: 1000\ndata: {\"on\":1}\n\n"
    _ => b"retry: 1000\ndata: {\"on\":-1}\n\n"
  }
  for i = self.readers.length() - 1; i >= 0; i = i - 1 {
    let r = self.readers[i]
    if !push(r.fd, state) ||
      (r.dashboard && sample.length() > 0 && !push(r.fd, sample)) {
      disconnect(r.fd)
      ignore(self.readers.remove(i))
    }
  }
}
