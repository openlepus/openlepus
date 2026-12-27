///|
/// Untrusted wire dimensions, also used for the browser preview. A plan never
/// grants write access. Slot offsets belong exclusively to the device.
pub struct StreamPlan {
  payload : Int32
  blocks : Int32
  prefix : Int32
  priv layout : Bundle
}

///|
/// OLUP replaces only the magic of the duplicated slot header. Derive table
/// size from validated dimensions, never from a sender-provided block count.
pub fn StreamPlan::parse(
  header : Bytes,
  length : Int32,
  compact~ : Bool = false,
) -> StreamPlan? {
  StreamPlan::from_view(header[:], length, compact~)
}

///|
fn StreamPlan::from_view(
  header : BytesView,
  length : Int32,
  compact~ : Bool,
) -> StreamPlan? {
  guard Bundle::layout(header, b"OLUP", compact~) is Some(layout) &&
    header[20:24] == b"OLIM"[:] &&
    header[RELEASE_START] != 0 else {
    return None
  }
  let mut ended = false
  for c in header[RELEASE_START:RELEASE_END] {
    match c {
      0 => ended = true
      b'A'..<=b'Z' | b'a'..<=b'z' | b'0'..<=b'9' | b'-' | b'.' | b'_' if !ended =>
        ()
      _ => return None
    }
  }
  let payload = layout.archive_offset - SIGNATURE_BYTES + layout.archive
  let blocks = (payload + BLOCK_BYTES - 1) / BLOCK_BYTES
  let prefix = SIGNED_HEADER_BYTES + blocks * DIGEST_BYTES
  guard length == payload + prefix && length <= MAX_PACKAGE_BYTES else {
    return None
  }
  Some({ payload, blocks, prefix, layout, })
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
pub fn StreamCursor::new(
  manifest : Bytes,
  length : Int32,
  compact~ : Bool = false,
) -> StreamCursor? {
  guard manifest.length() >= SECTOR_BYTES &&
    StreamPlan::from_view(manifest[:SECTOR_BYTES], length, compact~)
    is Some(plan) &&
    manifest.length() == plan.prefix - SIGNATURE_BYTES else {
    return None
  }
  Some({ manifest, plan, offset: 0, })
}

///|
/// Return the exact size required before a digest can be consumed.
pub fn StreamCursor::needed(self : StreamCursor) -> Int32 {
  block_size(self.plan.payload, self.offset)
}

///|
/// Verify the first sector and EFI image magic before accepting block zero.
fn StreamCursor::matches_slot(self : StreamCursor, start : BytesView) -> Bool {
  start.length() >= SECTOR_BYTES + 2 &&
  start[:4] == b"OLST"[:] &&
  start[4:SECTOR_BYTES] == self.manifest[4:SECTOR_BYTES] &&
  (if self.manifest[12:20] == b"bpi-r3sd"[:] {
    start.length() >= SECTOR_BYTES + 4 &&
    start[SECTOR_BYTES:SECTOR_BYTES + 4] == b"\xd0\x0d\xfe\xed"[:]
  } else {
    start[SECTOR_BYTES:SECTOR_BYTES + 2] == b"MZ"[:]
  })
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
  let pos = SECTOR_BYTES + offset / BLOCK_BYTES * DIGEST_BYTES
  guard digest[:] == self.manifest[pos:pos + DIGEST_BYTES] else { return None }
  self.offset += size
  Some(offset)
}

///|
/// Offsets are relative to the slot. Only the adapter chooses a physical disk.
pub struct ComponentCheck {
  offset : Int32
  length : Int32
  digest : BytesView
}

///|
/// Both the pre-boot verifier and the asynchronous Linux reader use the
/// signed kernel and archive ranges, in that order, after the final block.
pub fn StreamCursor::readback(self : StreamCursor) -> Array[ComponentCheck]? {
  guard self.needed() == 0 else { return None }
  let layout = self.plan.layout
  Some([
    {
      offset: SECTOR_BYTES,
      length: layout.kernel,
      digest: self.manifest[32:64],
    },
    {
      offset: layout.archive_offset - SIGNATURE_BYTES,
      length: layout.archive,
      digest: self.manifest[64:96],
    },
  ])
}

///|
pub fn StreamCursor::verify_components(
  self : StreamCursor,
  check : (Int32, Int32, BytesView) -> Bool raise?,
) -> Bool raise? {
  guard self.readback() is Some(parts) else { return false }
  for part in parts {
    guard check(part.offset, part.length, part.digest) else { return false }
  }
  true
}

///|
pub fn StreamPlan::root_offset(self : StreamPlan) -> Int32 {
  self.layout.archive_offset - SIGNATURE_BYTES
}
