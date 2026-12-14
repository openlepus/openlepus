///|
/// OLIM identifies the installation-capable revision of a direct OLST slot.
/// The signed body contains no target offsets. Length includes the RSA prefix.
pub(all) struct Bundle {
  kernel : Int32
  archive : Int32
  archive_offset : Int32
}

///|
pub fn Bundle::parse(header : Bytes, length : Int32) -> Bundle? {
  guard header.length() == 512 && header[20:24] == b"OLIM"[:] else {
    return None
  }
  Bundle::update(header, length)
}

///|
/// The Linux updater also handles signed EFI bundles without the installation flag.
pub fn Bundle::update(header : Bytes, length : Int32) -> Bundle? {
  guard has_header(header) else { return None }
  let kernel = word(header, 4)
  let archive = word(header, 8)
  let archive_offset = 768 + (kernel + 511) / 512 * 512
  guard length == archive_offset + archive else { return None }
  Some({ kernel, archive, archive_offset, })
}
