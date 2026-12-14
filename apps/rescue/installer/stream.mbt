///|
extern "C" fn prepare_stream(
  action : Int32,
  slot : Int32,
  prefix : Int32,
  size : Int32,
) -> Int32 = "stream_prepare"

///|
extern "C" fn write_block(offset : Int32, size : Int32) -> Int32 = "stream_store"

///|
#borrow(expected)
extern "C" fn check_component(
  sector : Int32,
  size : Int32,
  expected : Bytes,
) -> Int32 = "stream_check"

///|
#borrow(data)
extern "C" fn push(data : Bytes, offset : Int32, size : Int32) -> Int32 = "append_upload"

///|
/// The server owns one instance per authorized request and always calls close.
pub struct Stream {
  priv action : Int32
  priv length : Int32
  priv mut used : Int32
  priv mut needed : Int32
  priv mut header : Bytes
  priv mut cursor : @rescue.StreamCursor?
  priv mut opened : Bool
  priv mut slot : Int32
  priv mut error : Int32
}

///|
pub fn Stream::new(action : Int32, length : Int32) -> Stream {
  {
    action,
    length,
    used: 0,
    needed: 768,
    header: b"",
    cursor: None,
    opened: false,
    slot: 0,
    error: 0,
  }
}

///|
pub fn Stream::close(self : Stream) -> Unit {
  if self.opened {
    media_close()
    self.opened = false
  }
  self.cursor = None
}

///|
fn staged(pos : Int32, n : Int32) -> Bytes {
  let buf = FixedArray::make(n, b'\x00')
  guard copy(pos, buf, n) == 0 else { return b"" }
  Bytes::from_array(buf[:])
}

///|
fn Stream::authenticate(self : Stream) -> Int32 {
  let key = @proton_rsa.PublicKey::parse(trust_anchor) catch { _ => return 2 }
  let size = self.used - 256
  guard @proton_rsa.verify_pkcs1_sha256(key, digest(256, size), staged(0, 256)) else {
    return 2
  }
  guard @rescue.StreamCursor::new(staged(256, size), self.length)
    is Some(cursor) else {
    return 2
  }
  guard media_open() == 1 else { return 3 }
  self.opened = true
  self.slot = if self.action == 1 { 100352 } else { repair_target() }
  guard self.slot != 0 &&
    prepare_stream(self.action, self.slot, self.used, cursor.plan.payload) == 0 else {
    return 4
  }
  self.header = b"OLST" + staged(260, 508)
  self.cursor = Some(cursor)
  self.used = 0
  self.needed = cursor.needed()
  0
}

///|
fn Stream::advance(self : Stream) -> Int32 {
  if self.used == 768 && self.cursor is None {
    guard @rescue.StreamPlan::parse(staged(256, 512), self.length) is Some(plan) else {
      return 2
    }
    self.needed = plan.prefix
    return 0
  }
  guard self.cursor is Some(cursor) else { return self.authenticate() }
  let start = if self.used >= 514 { staged(0, 514) } else { b"" }
  guard cursor.consume(self.used, digest(0, self.used), start[:])
    is Some(offset) else {
    return 2
  }
  // Delay even the receipt until the first authenticated block matches.
  if offset == 0 && self.action == 1 {
    guard store(1, 11, 512) == 0 else { return 5 }
  }
  guard write_block(offset, self.used) == 0 else { return 5 }
  self.used = 0
  self.needed = cursor.needed()
  0
}

///|
/// Drain rejected bodies without writing or buffering them so that the client
/// can still receive a localized result over the same HTTP connection.
pub fn Stream::append(self : Stream, body : BytesView) -> Unit {
  let mut pos = 0
  while pos < body.length() && self.error == 0 {
    let n = (body.length() - pos).min(self.needed - self.used)
    guard n > 0 && push(body[pos:pos + n].to_owned(), self.used, n) == 0 else {
      self.error = 2
      return
    }
    pos += n
    self.used += n
    if self.used == self.needed {
      self.error = self.advance()
    }
  }
}

///|
/// Called only after the HTTP parser confirms a complete request.
pub fn Stream::finish(self : Stream, verified : () -> Bool) -> Int32 {
  guard self.error == 0 else { return self.error }
  guard self.opened &&
    self.cursor is Some(cursor) &&
    cursor.needed() == 0 &&
    self.used == 0 else {
    return 2
  }
  guard @rescue.Bundle::parse(self.header, cursor.plan.payload + 256)
    is Some(layout) &&
    check_component(1, layout.kernel, self.header[32:64].to_owned()) == 0 &&
    check_component(
      (layout.archive_offset - 256) / 512,
      layout.archive,
      self.header[64:96].to_owned(),
    ) ==
    0 else {
    return 5
  }
  guard verified() else { return 5 }
  if self.action == 1 {
    guard store(2, 128, 65536) == 0 &&
      store(3, 2048, 48 * 1024 * 1024) == 0 &&
      store(5, 10, 512) == 0 &&
      store(6, 0, 512) == 0 &&
      store(7, 8, 512) == 0 else {
      return 5
    }
  } else {
    guard store(if self.slot == 100352 { 7 } else { 8 }, 9, 512) == 0 else {
      return 5
    }
  }
  0
}
