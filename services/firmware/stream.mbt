///|
/// A full 128 KiB block can monopolize the management event loop on a
/// simulated CPU. Yield after 128 SHA-256 compression blocks. This changes
/// scheduling only. The authenticated block size and disk I/O stay the same.
const HASH_SLICE_BYTES = 8192

///|
async fn hash_slices(
  length : Int32,
  consume : (Int32, Int32) -> Unit,
) -> Unit noraise {
  for start = 0; start < length; {
    let end = (start + HASH_SLICE_BYTES).min(length)
    consume(start, end)
    @async.pause()
    continue end
  }
}

///|
async fn sha(data : Bytes) -> Bytes {
  let digest = @sha256.Digest::new()
  hash_slices(data.length(), (start, end) => {
    for b in data[start:end] {
      digest.write(b)
    }
  })
  @hex.decode(digest.check_sum())
}

///|
async fn stream_update(
  size : Int32?,
  source : &@io.BinaryReader,
  disk : UpdateDisk,
  current : @model.SystemSlot,
  report : (@model.Maintenance) -> Unit,
) -> Bool {
  let marker = (@rescue.LAYOUT_SECTOR * @rescue.SECTOR_BYTES).to_int64()
  guard @rescue.supported(
      disk.bytes(0L, @rescue.SECTOR_BYTES),
      disk.bytes(marker, @rescue.SECTOR_BYTES),
    ) &&
    disk.bytes(BootRecord::Confirmed.offset(), 4) == slot_tag(current) &&
    disk.bytes(BootRecord::Trial.offset(), @rescue.SECTOR_BYTES) ==
    Bytes::make(@rescue.SECTOR_BYTES, 0) &&
    size is Some(length) else {
    return false
  }
  guard length >= @rescue.SIGNED_HEADER_BYTES &&
    length <= @rescue.MAX_PACKAGE_BYTES else {
    return false
  }
  let signature = source.read_exactly(@rescue.SIGNATURE_BYTES)
  let header = source.read_exactly(@rescue.SECTOR_BYTES)
  guard @rescue.StreamPlan::parse(header, length) is Some(plan) else {
    return false
  }
  let manifest = header +
    source.read_exactly(plan.prefix - @rescue.SIGNED_HEADER_BYTES)
  let key = @proton_rsa.PublicKey::parse(@fs.read_text("/etc/update.pub"))
  guard @proton_rsa.verify_pkcs1_sha256(key, sha(manifest), signature) &&
    @rescue.StreamCursor::new(manifest, length) is Some(cursor) else {
    return false
  }
  let base = slot_offset(current.other())
  let written = write_progress(plan.payload, report)
  while cursor.needed() > 0 {
    let block = source.read_exactly(cursor.needed())
    guard cursor.consume(block.length(), sha(block), block[:]) is Some(pos) else {
      return false
    }
    disk.store(base + pos.to_int64(), block)
    written(pos + block.length())
    if pos == 0 {
      println("update: first block durable")
    }
  }
  guard source.read() is None else { return false }
  report(Verifying)
  @async.pause()
  guard cursor.readback() is Some(parts) else { return false }
  for part in parts {
    guard disk.hash(base + part.offset.to_int64(), part.length)[:] ==
      part.digest else {
      return false
    }
  }
  for line in @fs.read_text("/proc/self/status").split("\n") {
    if line.has_prefix("VmHWM:") {
      println("update: verified \{length} bytes \{line}")
    }
  }
  true
}
