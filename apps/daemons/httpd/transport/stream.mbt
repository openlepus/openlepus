///|
/// Limit the total ciphertext buffered before the handshake completes and
/// between application reads. A fragmented handshake can span many records.
const CONTROL_LIMIT : Int32 = 128 * 1024

///|
/// One reader and one writer may run concurrently. Only the reader waits
/// for inbound data. Either direction may produce outbound TLS records.
pub struct Stream {
  trace : Bool
  priv socket : @socket.Tcp
  priv tls : @tls.Conn
  priv lock : @async.Mutex
}

///|
async fn Stream::flush(self : Stream) -> Unit {
  let output = self.tls.take()
  if !output.is_empty() {
    @async.with_timeout(30000, () => self.socket.write(output))
  }
}

///|
async fn Stream::receive(self : Stream, remaining : Int32) -> Int32 {
  guard self.socket.read() is Some(data) else {
    fail("TLS EOF without close_notify")
  }
  guard @http.remaining_input(remaining, data.length()) is Some(left) else {
    fail("TLS input limit exceeded")
  }
  // Keep a KeyUpdate or alert in the same order as application writes.
  self.lock.acquire()
  defer self.lock.release()
  let result = Ok(self.tls.receive(data)) catch { err => Err(err) }
  self.flush()
  if result is Err(err) {
    raise err
  }
  left
}

///|
/// Read until plaintext or an authenticated close. The HTTP and WebSocket
/// handlers own their different idle deadlines.
pub async fn Stream::read(self : Stream) -> Bytes? {
  let mut remaining = CONTROL_LIMIT
  for ;; {
    let plain = self.tls.read()
    if !plain.is_empty() {
      return Some(plain)
    }
    if self.tls.is_closed() {
      return None
    }
    remaining = self.receive(remaining)
  }
}

///|
/// Flush in bounded chunks even if the response spans many TLS records.
pub async fn Stream::write(self : Stream, data : BytesView) -> Unit {
  self.lock.acquire()
  defer self.lock.release()
  for start = 0; start < data.length(); start = start + 16384 {
    self.tls.write(data[start:start + 16384])
    self.flush()
  }
}

///|
pub fn Stream::h2(self : Stream) -> Bool {
  self.tls.alpn() == Some("h2")
}
