///|
pub const LINUX_MEDIA_PATH = "/api/v1/diagnostics/media"

///|
/// Read-only diagnosis. No value here grants permission to write.
#derive(Eq, Debug)
pub(all) enum Media {
  Unavailable
  Missing
  Unverified
  Blank
  Incomplete
  Unsupported
  Damaged
  Recognized
  Unreadable
  Multiple
}

///|
pub fn Media::code(self : Media) -> String {
  match self {
    Unavailable => "unavailable"
    Missing => "missing"
    Unverified => "unverified"
    Blank => "blank"
    Incomplete => "incomplete"
    Unsupported => "unsupported"
    Damaged => "damaged"
    Recognized => "recognized"
    Unreadable => "unreadable"
    Multiple => "multiple"
  }
}

///|
/// Only the 145 MiB virt-a64 MBR layout is understood here.
/// Sector 10 identifies the new format independently of either boot slot.
pub fn supported(mbr : Bytes, marker : Bytes) -> Bool {
  guard mbr.length() == SECTOR_BYTES &&
    marker.length() == SECTOR_BYTES &&
    marker[:12] == b"OLRCvirt-a64"[:] &&
    mbr[510:] == b"\x55\xaa"[:] else {
    return false
  }
  // UEFI legacy MBR, section 5.2.1. Four 16-byte records start at byte 446.
  // The direct layout has data, state, a combined A/B partition and identity.
  for
    i, (start, size) in [
      (2048, 32768),
      (34816, 65536),
      (SLOT_A_SECTOR, 196608),
      (128, 128),
    ] {
    let off = 446 + i * 16
    guard mbr[off + 4] == 0x83 &&
      mbr[off + 8:off + 16] is [i32le(lba), i32le(count)] &&
      lba == start &&
      count == size else {
      return false
    }
  }
  true
}

///|
pub fn has_header(header : Bytes) -> Bool {
  Bundle::layout(header[:], b"OLST") is Some(_)
}

///|
/// Only the installer can authorize writes after a fresh media probe.
#derive(Eq, Debug)
pub(all) enum Operation {
  Install
  Repair
}

///|
pub fn Operation::path(self : Operation) -> Bytes {
  match self {
    Install => b"/install"
    Repair => b"/repair"
  }
}

///|
pub fn Media::action(self : Media) -> Operation? {
  match self {
    Blank | Incomplete => Some(Install)
    Recognized | Damaged => Some(Repair)
    Unavailable | Missing | Unverified | Unsupported | Unreadable | Multiple =>
      None
  }
}
