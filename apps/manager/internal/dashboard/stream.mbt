///|
fn disk_bytes(disk : Int32, offset : Int64, size : Int32) -> Bytes raise {
  let buf = FixedArray::make(size, b'\x00')
  guard read_at(disk, buf, size.to_int64(), offset) == size.to_int64() else {
    fail("device read")
  }
  Bytes::from_array(buf[:])
}

///|
fn sha(data : Bytes) -> Bytes raise {
  let digest = @sha256.Digest::new()
  for b in data {
    digest.write(b)
  }
  @hex.decode(digest.check_sum())
}

///|
fn disk_hash(disk : Int32, start : Int64, length : Int32) -> Bytes raise {
  let digest = @sha256.Digest::new()
  for pos = 0; pos < length; pos = pos + 131072 {
    let size = if length - pos < 131072 { length - pos } else { 131072 }
    for b in disk_bytes(disk, start + pos.to_int64(), size) {
      digest.write(b)
    }
  }
  @hex.decode(digest.check_sum())
}

///|
async fn stream_update(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  disk : Int32,
  current : String,
  next : String,
) -> Bool {
  guard (current == "A" || current == "B") &&
    @rescue.supported(disk_bytes(disk, 0L, 512), disk_bytes(disk, 5120L, 512)) &&
    disk_bytes(disk, 4096L, 4) == @utf8.encode(current + "OK!") &&
    disk_bytes(disk, 4608L, 512) == Bytes::make(512, 0) &&
    req.headers.get("Content-Length") is Some(value) else {
    return false
  }
  let length = @string.parse_int(value, radix=10) catch { _ => return false }
  guard length >= 2304 && length <= 48 * 1048576 else { return false }
  let signature = conn.read_exactly(256)
  let header = conn.read_exactly(512)
  guard @rescue.StreamPlan::parse(header, length) is Some(plan) else {
    return false
  }
  let manifest = header + conn.read_exactly(plan.prefix - 768)
  let key = @proton_rsa.PublicKey::parse(@fs.read_text("/etc/update.pub"))
  guard @proton_rsa.verify_pkcs1_sha256(key, sha(manifest), signature) &&
    @rescue.StreamCursor::new(manifest, length) is Some(cursor) &&
    @rescue.Bundle::parse(b"OLST" + header[4:].to_owned(), plan.payload + 256)
    is Some(layout) else {
    return false
  }
  let base = (if next == "B" { 97L } else { 49L }) * 1048576L
  while cursor.needed() > 0 {
    let block = conn.read_exactly(cursor.needed())
    guard cursor.consume(block.length(), sha(block), block[:]) is Some(pos) else {
      return false
    }
    store(disk, base + pos.to_int64(), block)
    if pos == 0 {
      println("update: first block durable")
    }
  }
  guard conn.read() is None &&
    disk_hash(disk, base + 512L, layout.kernel)[:] == header[32:64] &&
    disk_hash(
      disk,
      base + (layout.archive_offset - 256).to_int64(),
      layout.archive,
    )[:] ==
    header[64:96] else {
    return false
  }
  for line in @fs.read_text("/proc/self/status").split("\n") {
    if line.has_prefix("VmHWM:") {
      println("update: verified \{length} bytes \{line}")
    }
  }
  true
}
