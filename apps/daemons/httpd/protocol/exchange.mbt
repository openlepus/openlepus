///|
/// Budgets apply to an entire stage, including any fragmented reads.
pub const HEAD_MS = 10000

///|
pub const CONNECT_MS = 3000

///|
pub const RESPONSE_MS = 60000

///|
pub const TUNNEL_IDLE_MS = 60000

///|
pub const TUNNEL_WRITE_MS = 30000

///|
priv enum Phase {
  Reading
  Checking(@http1.Request)
  Waiting
  Responding
  Finished
}

///|
/// One exchange owns both HTTP parsers. Upload and response reads can
/// overlap until the manager replies. No client or manager socket is held.
struct Exchange {
  client : @http1.Conn
  manager : @http1.Conn
  mut phase : Phase
}

///|
pub fn Exchange::new() -> Exchange {
  {
    client: @http1.Conn::new(Server),
    manager: @http1.Conn::new(Client),
    phase: Reading,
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
  interim : Bytes?
  body_ms : Int32?
  reply_ms : Int32
}

///|
/// Consume the parsed credentials once. Only the reconstructed request
/// survives admission. Finish an empty body before a possible upgrade.
pub fn Exchange::authorize(
  self : Exchange,
  address : String,
  verify : (String) -> Bool,
) -> Result[Forward, Bytes] {
  guard self.phase is Checking(request) else { return Err(refused(400)) }
  self.phase = Finished
  let outgoing = match admit(request, address, verify) {
    Ok(outgoing) => outgoing
    Err(status) => return Err(refused(status, target=request.target))
  }
  let head = self.manager.send(Request(outgoing)) catch {
    _ => return Err(refused(502))
  }
  let body = outgoing.body is Sized(n) && n > 0
  if !body {
    guard (self.client.next() catch { _ => Closed }) is End([]) else {
      return Err(refused(400))
    }
    let _ = self.manager.send(End([])) catch { _ => return Err(refused(502)) }
  }
  // Allow the manager's 120 s firmware deadline within the browser's 150 s.
  let upload = body &&
    outgoing.target == @model.AdminAction::System(Install).path()
  self.phase = Waiting
  Ok({
    head,
    interim: if request.expects {
      Some(@http1.continue_)
    } else {
      None
    },
    body_ms: if upload {
      Some(130000)
    } else if body {
      Some(10000)
    } else {
      None
    },
    reply_ms: if upload {
      150000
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
/// Never append another HTTP response after a partial body or upgrade.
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
/// Drain buffered data with None. Some(b"") signals EOF. The final bytes
/// can include a terminating chunk. Do not forward untrusted trailers.
fn transfer(
  source : @http1.Conn,
  destination : @http1.Conn,
  input : Bytes?,
) -> Transfer raise {
  if input is Some(bytes) {
    source.receive(bytes)
  }
  match source.next() {
    NeedData => Read
    Data(data) => Write(destination.send(Data(data)))
    End(_) => End(destination.send(End([])))
    _ => fail("unexpected HTTP body framing")
  }
}

///|
/// A manager response retires any outstanding upload immediately.
pub fn Exchange::upload(self : Exchange, input : Bytes?) -> Transfer raise {
  guard self.phase is Waiting else { return End(b"") }
  transfer(self.client, self.manager, input)
}

///|
pub(all) enum ReplyHead {
  Response(Bytes, status~ : Int32)
  Upgrade(Bytes, to_manager~ : Bytes, to_client~ : Bytes)
}

///|
/// The parsers verify that a switching response follows an upgrade
/// request. Hand off any coalesced non-HTTP bytes in their original order.
pub fn Exchange::reply(self : Exchange, data : Bytes) -> ReplyHead? raise {
  guard self.phase is Waiting else { fail("unexpected manager response") }
  match receive(self.manager, data) {
    NeedData => None
    Informational(reply) if reply.status == 101 => {
      let head = self.client.send(Informational(protect(reply)))
      self.phase = Finished
      Some(
        Upgrade(
          head,
          to_manager=self.client.trailing(),
          to_client=self.manager.trailing(),
        ),
      )
    }
    Response(reply) => {
      let head = self.client.send(Response(protect(reply)))
      self.phase = Responding
      Some(Response(head, status=reply.status))
    }
    _ => fail("unexpected manager response")
  }
}

///|
pub fn Exchange::download(self : Exchange, input : Bytes?) -> Transfer raise {
  guard self.phase is Responding else { fail("unexpected manager body") }
  let step = transfer(self.manager, self.client, input)
  if step is End(_) {
    self.phase = Finished
  }
  step
}
