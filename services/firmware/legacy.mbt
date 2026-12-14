///|
fn valid_package(prefix : BytesView, size : Int32) -> Bool {
  let sector = @rescue.SECTOR_BYTES
  prefix.length() >= sector + 2 &&
  prefix[sector:sector + 2] == b"MZ"[:] &&
  @rescue.Bundle::update(
    prefix[:sector].to_owned(),
    size + @rescue.SIGNATURE_BYTES,
  )
  is Some(_)
}

///|
/// OLST signs the entire payload. Keep one capped file in the guest's
/// volatile filesystem. Never start writing a slot before verification.
async fn stage_legacy(
  source : &@io.BinaryReader,
  path : String,
) -> (Bytes, Int32)? {
  let signature = source.read_exactly(@rescue.SIGNATURE_BYTES) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return None
  }
  let file = @fs.create(path, permission=0o600)
  defer file.close()
  let mut size = 0
  let limit = @rescue.MAX_PACKAGE_BYTES - @rescue.SIGNATURE_BYTES
  while source.read() is Some(chunk) {
    guard chunk.length() <= limit - size else { return None }
    file.write(chunk)
    size += chunk.length()
  }
  guard size >= @rescue.SECTOR_BYTES + 2 else { return None }
  Some((signature, size))
}

///|
async fn legacy_update(
  source : &@io.BinaryReader,
  disk : UpdateDisk,
  current : @model.BootSlot,
  report : (@model.Maintenance) -> Unit,
) -> @model.SystemSlot? {
  let payload = "/run/update.bin"
  let sig = "/run/update.sig"
  defer @fs.remove(payload, allow_missing=true)
  defer @fs.remove(sig, allow_missing=true)
  guard stage_legacy(source, payload) is Some((signature, size)) else {
    return None
  }
  let file = @fs.open(payload, mode=ReadOnly)
  defer file.close()
  guard valid_package(file.peek_exactly(@rescue.SECTOR_BYTES + 2), size) else {
    return None
  }
  report(Verifying)
  @fs.write_binary(sig, signature, permission=0o600)
  let result = @process.run(
    "/usr/bin/openssl",
    [
      "dgst", "-sha256", "-verify", "/etc/update.pub", "-signature", sig, payload,
    ],
    stdout=Collect,
    stderr=Collect,
  )
  guard result.exit_code == 0 else { return None }
  let active = match current {
    Recovery => disk.confirmed()
    System(slot) => slot
  }
  let next = active.other()
  let base = slot_offset(next)
  let written = write_progress(size, report)
  println("update: writing inactive slot")
  for pos = 0; pos < size; {
    let block = file.read_exactly((size - pos).min(@rescue.BLOCK_BYTES))
    disk.store(base + pos.to_int64(), block)
    written(pos + block.length())
    continue pos + block.length()
  }
  Some(next)
}
