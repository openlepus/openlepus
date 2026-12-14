///|
/// OLIM identifies the installation-capable revision of a direct OLST slot.
/// The signed body contains no target offsets. Length includes the RSA prefix.
pub(all) struct Bundle {
  kernel : Int32
  archive : Int32
  archive_offset : Int32
}

///|
/// OLST and OLUP share the board, dimensions and sector padding. Offsets here
/// include the 256-byte signature of the original OLST package.
fn Bundle::layout(header : BytesView, magic : Bytes) -> Bundle? {
  guard header.length() == SECTOR_BYTES &&
    header[:4] == magic[:] &&
    header[12:20] == b"virt-a64"[:] &&
    header[4:12] is [i32le(kernel), i32le(archive)] &&
    kernel > 0 &&
    kernel <= 16 * 1024 * 1024 &&
    archive > 0 &&
    archive <= 31 * 1024 * 1024 &&
    archive % SECTOR_BYTES == 0 else {
    return None
  }
  let padded_kernel = (kernel + SECTOR_BYTES - 1) / SECTOR_BYTES * SECTOR_BYTES
  let archive_offset = SIGNED_HEADER_BYTES + padded_kernel
  Some({ kernel, archive, archive_offset, })
}

///|
pub fn Bundle::parse(header : Bytes, length : Int32) -> Bundle? {
  guard header.length() == SECTOR_BYTES && header[20:24] == b"OLIM"[:] else {
    return None
  }
  Bundle::update(header, length)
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
