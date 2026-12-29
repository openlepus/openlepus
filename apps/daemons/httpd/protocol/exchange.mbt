///|
/// Budgets apply to an entire stage, including any fragmented reads.
pub const UPLOAD_MS = 130000

///|
pub const INSTALL_REPLY_MS = 150000

///|
pub const HEAD_MS = 10000

///|
pub const CONNECT_MS = 3000

///|
pub const RESPONSE_MS = 60000

///|
pub const STREAM_IDLE_MS = 60000

///|
priv enum Phase {
  Reading
  Checking(@http1.Request)
  Waiting
  Responding
  Finished
}

///|
/// One exchange owns the external HTTP parser. Upload and response reads can
/// overlap until the manager replies. No client or manager socket is held.
struct Exchange {
  client : @http1.Conn
  metadata : @buffer.Buffer
  mut needed : Int32
  mut left : Int32
  mut phase : Phase
  mut observe : Bool
  events : @buffer.Buffer
}

///|
pub fn Exchange::new() -> Exchange {
  {
    client: @http1.Conn::new(Server),
    metadata: @buffer.Buffer(),
    needed: PREFIX,
    left: 0,
    phase: Reading,
    observe: false,
    events: @buffer.Buffer(),
  }
}

///|
pub(all) enum RequestHead {
  Incomplete
  Received(home~ : Bool)
  Rejected(Bytes)
}

///|
fn receive(
  conn : @http1.Conn,
  data : Bytes,
) -> @http1.Event raise @http1.Refused {
  conn.receive(data)
  conn.next()
}

///|
/// Empty input signals EOF. A complete head awaits admission before the
/// adapter may connect to the manager or acknowledge an expectation.
pub fn Exchange::request(self : Exchange, data : Bytes) -> RequestHead {
  guard self.phase is Reading else { return Rejected(refused(400)) }
  let event = receive(self.client, data) catch {
    err => {
      self.phase = Finished
      return Rejected(refused(err.status()))
    }
  }
  match event {
    NeedData => Incomplete
    Request(request) => {
      self.phase = Checking(request)
      Received(home=request.verb == "GET" && request.target == "/")
    }
    _ => {
      self.phase = Finished
      Rejected(refused(400))
    }
  }
}

///|
/// Send the optional interim reply only after a successful connection.
/// An absent body budget means the request has already ended.
pub struct Forward {
  head : Bytes
  observe : Bool
  interim : Bytes?
  body_ms : Int32?
  reply_ms : Int32
}

///|
/// Consume the parsed credentials once. Only the reconstructed request
/// survives admission.
pub fn Exchange::authorize(
  self : Exchange,
  address : String,
) -> Result[Forward, Bytes] {
  guard self.phase is Checking(request) else { return Err(refused(400)) }
  self.phase = Finished
  let outgoing = match admit(request, address) {
    Ok(outgoing) => outgoing
    Err(status) => return Err(refused(status, target=request.target))
  }
  self.observe = outgoing.kind is Observe
  let head = outgoing.encode()
  guard head.length() <= PREFIX + MAX_METADATA else { return Err(refused(400)) }
  let body = outgoing.length > 0
  if !body {
    guard (self.client.next() catch { _ => Closed }) is End([]) else {
      return Err(refused(400))
    }
  }
  // Allow the manager's 120 s firmware deadline within the browser's 150 s.
  let upload = outgoing.upload()
  self.phase = Waiting
  Ok({
    head,
    observe: self.observe,
    interim: if request.expects {
      Some(@http1.continue_)
    } else {
      None
    },
    body_ms: if upload {
      Some(UPLOAD_MS)
    } else if body {
      Some(10000)
    } else {
      None
    },
    reply_ms: if upload {
      INSTALL_REPLY_MS
    } else {
      RESPONSE_MS
    },
  })
}

///|
pub(all) enum Failure {
  RequestTimeout
  GatewayTimeout
  GatewayError
}

///|
/// A failure can generate one final reply until the response starts.
/// Never append another HTTP response after a partial body.
pub fn Exchange::failed(self : Exchange, reason : Failure) -> Bytes? {
  guard self.phase is (Reading | Checking(_) | Waiting) else { return None }
  self.phase = Finished
  Some(
    refused(
      match reason {
        RequestTimeout => 408
        GatewayTimeout => 504
        GatewayError => 502
      },
    ),
  )
}

///|
pub(all) enum Transfer {
  Read
  Write(Bytes)
  End(Bytes)
}

///|
/// Only the external stream has HTTP framing.
pub fn Exchange::upload(self : Exchange, input : Bytes?) -> Transfer raise {
  guard self.phase is Waiting else { return End(b"") }
  if input is Some(bytes) {
    self.client.receive(bytes)
  }
  match self.client.next() {
    NeedData => Read
    Data(piece) => Write(piece)
    End(_) => End(b"")
    _ => fail("invalid client body")
  }
}

///|
pub struct ReplyHead {
  wire : Bytes
  status : Int32
}

///|
/// Buffer only the bounded envelope. Preserve any coalesced body bytes.
pub fn Exchange::reply(self : Exchange, data : Bytes) -> ReplyHead? raise {
  guard self.phase is Waiting && !data.is_empty() else {
    fail("missing local reply")
  }
  let mut pos = 0
  while self.metadata.length() < self.needed {
    let n = (self.needed - self.metadata.length()).min(data.length() - pos)
    self.metadata.write_bytesview(data[pos:pos + n])
    pos += n
    if self.metadata.length() < self.needed {
      return None
    }
    if self.needed == PREFIX {
      self.needed += packet_size(self.metadata.to_bytes())
    }
  }
  let answer = Answer::decode(self.metadata.to_bytes(), events=self.observe)
  self.observe = self.observe && answer.status == 200 && answer.length == 0
  let response = external(answer)
  let head = self.client.send(Response(response))
  let count = data.length() - pos
  if self.observe {
    self.phase = Responding
    self.events.write_bytesview(data[pos:])
    return Some({ wire: head, status: answer.status, })
  }
  guard count <= answer.length else { fail("excess local body") }
  self.left = answer.length - count
  self.phase = Responding
  let wire = if count == 0 {
    head
  } else {
    head + self.client.send(Data(data[pos:].to_owned()))
  }
  Some({ wire, status: answer.status, })
}

///|
pub fn Exchange::download(self : Exchange, input : Bytes?) -> Transfer raise {
  guard self.phase is Responding else { fail("unexpected local body") }
  if self.observe {
    if input is Some(data) {
      guard !data.is_empty() else { fail("closed observation") }
      self.events.write_bytesview(data)
    }
    if self.events.length() < 4 {
      return Read
    }
    let bytes = self.events.to_bytes()
    let end = 4 + event_size(bytes[:4].to_owned())
    if bytes.length() < end {
      return Read
    }
    self.events.reset()
    self.events.write_bytesview(bytes[end:])
    return Write(self.client.send(Data(event_data(bytes[4:end].to_owned()))))
  }
  if self.left == 0 {
    self.phase = Finished
    return End(self.client.send(End([])))
  }
  guard input is Some(bytes) else { return Read }
  guard bytes.length() > 0 && bytes.length() <= self.left else {
    fail("invalid local body")
  }
  self.left -= bytes.length()
  Write(self.client.send(Data(bytes)))
}
