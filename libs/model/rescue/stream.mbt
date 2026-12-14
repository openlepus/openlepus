///|
/// Untrusted wire dimensions, also used for the browser preview. A plan never
/// grants write access. Slot offsets belong exclusively to the device.
pub struct StreamPlan {
  payload : Int32
  blocks : Int32
  prefix : Int32
}

///|
/// OLUP replaces only the magic of the duplicated slot header. Derive table
/// size from validated dimensions, never from a sender-provided block count.
pub fn StreamPlan::parse(header : Bytes, length : Int32) -> StreamPlan? {
  guard header.length() == 512 &&
    header[:4] == b"OLUP"[:] &&
    header[20:24] == b"OLIM"[:] &&
    header[96] != 0 &&
    has_header(b"OLST" + header[4:].to_owned()) else {
    return None
  }
  let mut ended = false
  for i in 96..<136 {
    let c = header[i].to_int()
    if c == 0 {
      ended = true
    } else if ended ||
      !((c >= 65 && c <= 90) ||
      (c >= 97 && c <= 122) ||
      (c >= 48 && c <= 57) ||
      c == 45 ||
      c == 46 ||
      c == 95) {
      return None
    }
  }
  let payload = 512 + (word(header, 4) + 511) / 512 * 512 + word(header, 8)
  let blocks = (payload + 131071) / 131072
  let prefix = 768 + blocks * 32
  guard length == payload + prefix && length <= 48 * 1024 * 1024 else {
    return None
  }
  Some({ payload, blocks, prefix, })
}

///|
/// Platform adapters authenticate the exact manifest with their pinned key
/// before opening this cursor. No payload bytes are retained in the cursor.
pub struct StreamCursor {
  priv manifest : Bytes
  plan : StreamPlan
  priv mut offset : Int32
}

///|
/// Excludes the RSA signature. On disk, the payload begins with OLST.
pub fn StreamCursor::new(manifest : Bytes, length : Int32) -> StreamCursor? {
  guard manifest.length() >= 512 &&
    StreamPlan::parse(manifest[:512].to_owned(), length) is Some(plan) &&
    manifest.length() == plan.prefix - 256 else {
    return None
  }
  Some({ manifest, plan, offset: 0, })
}

///|
/// Return the exact size required before a digest can be consumed.
pub fn StreamCursor::needed(self : StreamCursor) -> Int32 {
  let left = self.plan.payload - self.offset
  if left < 131072 {
    left
  } else {
    131072
  }
}

///|
/// Verify the first sector and EFI image magic before accepting block zero.
fn StreamCursor::matches_slot(self : StreamCursor, start : BytesView) -> Bool {
  start.length() >= 514 &&
  start[:4] == b"OLST"[:] &&
  start[4:512] == self.manifest[4:512] &&
  start[512:514] == b"MZ"[:]
}

///|
/// Call with the actual digest of the buffered bytes. The returned offset is
/// relative to the selected slot. Abort the transfer if durable readback fails.
pub fn StreamCursor::consume(
  self : StreamCursor,
  size : Int32,
  digest : Bytes,
  start : BytesView,
) -> Int32? {
  let offset = self.offset
  guard size > 0 &&
    size == self.needed() &&
    (offset != 0 || self.matches_slot(start)) else {
    return None
  }
  let pos = 512 + offset / 131072 * 32
  guard digest[:] == self.manifest[pos:pos + 32] else { return None }
  self.offset += size
  Some(offset)
}
