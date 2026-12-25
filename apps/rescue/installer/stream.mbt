///|
extern "C" fn begin_scan(
  action : Int32,
  slot : Int32,
  prefix : Int32,
  size : Int32,
) -> Int32 = "stream_prepare"

///|
extern "C" fn write_block(sector : Int32, size : Int32) -> Int32 = "stream_store"

///|
extern "C" fn scan_batch() -> Int32 = "stream_scan"

///|
extern "C" fn begin_check(sector : Int32, size : Int32) -> Int32 = "stream_check"

///|
#borrow(expected)
extern "C" fn readback(expected : Bytes) -> Int32 = "stream_readback"

///|
fn Stream::prepare_stream(
  self : Stream,
  action : Int32,
  slot : Int32,
  prefix : Int32,
  size : Int32,
) -> Int32 {
  let mut status = begin_scan(action, slot, prefix, size)
  while status == 1 {
    (self.pump)()
    status = scan_batch()
  }
  status
}

///|
fn Stream::check_component(
  self : Stream,
  sector : Int32,
  size : Int32,
  expected : Bytes,
) -> Int32 {
  let mut status = begin_check(sector, size)
  while status == 1 {
    (self.pump)()
    status = readback(expected)
  }
  status
}

///|
#borrow(data)
extern "C" fn push(data : Bytes, offset : Int32, size : Int32) -> Int32 = "append_upload"

///|
/// The server owns one instance per authorized request and always calls close.
pub struct Stream {
  action : @rescue.Operation
  mut receipt_attempted : Bool
  mut progress : Int32?
  priv pump : () -> Unit
  priv length : Int32
  priv mut used : Int32
  priv mut needed : Int32
  priv mut cursor : @rescue.StreamCursor?
  priv mut opened : Bool
  priv mut slot : Int32
  priv mut error : Int32
}

///|
pub fn Stream::new(
  action : @rescue.Operation,
  length : Int32,
  pump : () -> Unit,
) -> Stream {
  {
    action,
    pump,
    receipt_attempted: false,
    progress: None,
    length,
    used: 0,
    needed: @rescue.SIGNED_HEADER_BYTES,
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
  let size = self.used - @rescue.SIGNATURE_BYTES
  guard @proton_rsa.verify_pkcs1_sha256(
    key,
    digest(@rescue.SIGNATURE_BYTES, size),
    staged(0, @rescue.SIGNATURE_BYTES),
  ) else {
    return 2
  }
  guard @rescue.StreamCursor::new(
      staged(@rescue.SIGNATURE_BYTES, size),
      self.length,
    )
    is Some(cursor) else {
    return 2
  }
  guard media_open() == 1 else { return 3 }
  self.opened = true
  self.slot = if self.action == Install {
    @rescue.SLOT_A_SECTOR
  } else {
    repair_target()
  }
  guard (
      self.slot == @rescue.SLOT_A_SECTOR ||
      (self.action == Repair && self.slot == @rescue.SLOT_B_SECTOR)
    ) &&
    self.prepare_stream(
      operation_id(self.action),
      self.slot,
      self.used,
      cursor.plan.payload,
    ) ==
    0 else {
    return 4
  }
  self.cursor = Some(cursor)
  self.used = 0
  self.needed = cursor.needed()
  0
}

///|
fn Stream::advance(self : Stream) -> Int32 {
  if self.used == @rescue.SIGNED_HEADER_BYTES && self.cursor is None {
    guard @rescue.StreamPlan::parse(
        staged(@rescue.SIGNATURE_BYTES, @rescue.SECTOR_BYTES),
        self.length,
      )
      is Some(plan) else {
      return 2
    }
    self.needed = plan.prefix
    return 0
  }
  guard self.cursor is Some(cursor) else { return self.authenticate() }
  let prefix = @rescue.SECTOR_BYTES + 2
  let start = if self.used >= prefix { staged(0, prefix) } else { b"" }
  guard cursor.consume(self.used, digest(0, self.used), start[:])
    is Some(offset) else {
    return 2
  }
  // Delay even the receipt until the first authenticated block matches.
  if offset == 0 && self.action == Install {
    // A failed flush or readback can still leave a receipt on disk.
    self.receipt_attempted = true
    guard store(Receipt, self.slot, 0) else { return 5 }
  }
  let sector = self.slot + offset / @rescue.SECTOR_BYTES
  guard write_block(sector, self.used) == 0 else { return 5 }
  self.progress = Some(
    @rescue.write_percent(offset + self.used, cursor.plan.payload),
  )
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
  guard cursor.verify_components((offset, length, expected) => {
    self.check_component(
      offset / @rescue.SECTOR_BYTES,
      length,
      expected.to_owned(),
    ) ==
    0
  }) else {
    return 5
  }
  guard verified() else { return 5 }
  guard commit(self.action, self.slot, None) else { return 5 }
  0
}
