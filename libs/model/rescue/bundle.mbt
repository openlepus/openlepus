///|
/// OLIM identifies the installation-capable revision of a direct OLST slot.
/// The signed body contains no target offsets. Length includes the RSA prefix.
pub(all) struct Bundle {
  kernel : Int32
  archive : Int32
  archive_offset : Int32
}

///|
fn archive_sector(
  kernel : Int32,
) -> Int32 where {
  proof_require: kernel > 0 && kernel <= 16777216,
  proof_ensure: n => n >= 2 && n <= 32769,
  proof_ensure: n => (n - 2) * 512 < kernel && kernel <= (n - 1) * 512,
} {
  1 + (kernel + SECTOR_BYTES - 1) / SECTOR_BYTES
}

///|
/// OLST and OLUP share the board, dimensions and sector padding. Offsets here
/// include the 256-byte signature of the original OLST package.
fn Bundle::layout(
  header : BytesView,
  magic : Bytes,
  compact~ : Bool = false,
) -> Bundle? {
  guard header.length() == SECTOR_BYTES &&
    header[:4] == magic[:] &&
    header[12:20] == (if compact { b"bpi-r3sd" } else { b"virt-a64" })[:] &&
    header[4:12] is [i32le(kernel), i32le(archive)] &&
    kernel > 0 &&
    kernel <= 16 * 1024 * 1024 &&
    archive > 0 &&
    archive <= (if compact { 16 } else { 31 }) * 1024 * 1024 &&
    archive % SECTOR_BYTES == 0 else {
    return None
  }
  let archive_offset = SIGNATURE_BYTES + archive_sector(kernel) * SECTOR_BYTES
  Some({ kernel, archive, archive_offset, })
}

///|
pub fn Bundle::slot(header : Bytes) -> Bundle? {
  guard header.length() == SECTOR_BYTES && header[20:24] == b"OLIM"[:] else {
    return None
  }
  Bundle::layout(header[:], b"OLST")
}

///|
pub fn Bundle::parse(header : Bytes, length : Int32) -> Bundle? {
  guard Bundle::slot(header) is Some(layout) &&
    length == layout.archive_offset + layout.archive else {
    return None
  }
  Some(layout)
}

///|
/// The Linux updater also handles signed EFI bundles without the installation flag.
pub fn Bundle::update(header : Bytes, length : Int32) -> Bundle? {
  guard Bundle::layout(header[:], b"OLST") is Some(layout) &&
    length == layout.archive_offset + layout.archive else {
    return None
  }
  Some(layout)
}
