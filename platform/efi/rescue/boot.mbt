// SPDX-License-Identifier: Apache-2.0

///|
#borrow(data)
extern "C" fn write_sectors(lba : Int32, count : Int32, data : Bytes) -> Int32 = "media_write"

///|
// Direct boot consumes the whole sector. The adapter flushes and verifies it.
fn consume_boot_request() -> Int32 {
  write_sectors(@rescue.TRIAL_SECTOR, 1, Bytes::make(@rescue.SECTOR_BYTES, 0))
}

///|
fn digest_text(bytes : BytesView) -> String {
  let digits = b"0123456789abcdef"
  let text = StringBuilder()
  for byte in bytes {
    text.write_char(digits[byte.to_int() >> 4].to_char())
    text.write_char(digits[byte.to_int() & 15].to_char())
  }
  text.to_string()
}

///|
#borrow(actual)
extern "C" fn boot_read(
  index : Int32,
  sector : Int32,
  size : Int32,
  actual : Bytes,
) -> Int32 = "boot_read"

///|
extern "C" fn boot_release(index : Int32) -> Unit = "boot_release"

///|
extern "C" fn handoff(
  slot : Int32,
  trial : Int32,
  archive_sector : Int32,
  archive : Int32,
) -> Unit = "direct_boot_start"

///|
fn verify_payload(
  index : Int32,
  sector : Int32,
  size : Int32,
  expected : BytesView,
) -> Bool {
  let actual = Bytes::make(32, 0)
  guard boot_read(index, sector, size, actual) == 0 else { return false }
  let component = if index == 0 { "kernel" } else { "archive" }
  console("OpenLepus EFI: \{component} read\r\n\u0000")
  guard actual[:] == expected else {
    boot_release(index)
    console(
      "OpenLepus EFI: sha256 for \{component} \{digest_text(actual[:])} != \{digest_text(expected)}\r\n\u0000",
    )
    return false
  }
  console("OpenLepus EFI: \{component} verified\r\n\u0000")
  true
}

///|
fn start_boot_slot(slot : Int32, trial : Int32) -> Unit {
  let name = match slot {
    0 => "A"
    1 => "B"
    _ => return
  }
  console("OpenLepus EFI: checking slot \{name} trial=\{trial}\r\n\u0000")
  defer console("OpenLepus EFI: failed slot \{name}\r\n\u0000")
  let start = if slot == 0 {
    @rescue.SLOT_A_SECTOR
  } else {
    @rescue.SLOT_B_SECTOR
  }
  guard boot_sector(start) is Some(header) &&
    @rescue.Bundle::slot(header) is Some(layout) else {
    return
  }
  let offset = (layout.archive_offset - @rescue.SIGNATURE_BYTES) /
    @rescue.SECTOR_BYTES
  guard verify_payload(0, start + 1, layout.kernel, header[32:64]) else {
    return
  }
  defer boot_release(0)
  guard verify_payload(1, start + offset, layout.archive, header[64:96]) else {
    return
  }
  boot_release(1)
  handoff(slot, trial, start + offset, layout.archive)
}

///|
fn boot_sector(lba : Int32) -> Bytes? {
  let buf = FixedArray::make(@rescue.SECTOR_BYTES, b'\x00')
  if sector(lba, buf) == 0 {
    Some(Bytes::from_array(buf[:]))
  } else {
    None
  }
}

///|
#derive(Eq)
enum BootSlot {
  A
  B
}

///|
fn BootSlot::index(self : BootSlot) -> Int32 {
  match self {
    A => 0
    B => 1
  }
}

///|
fn boot_slot(record : Bytes) -> BootSlot? {
  match record[:] {
    [b'A', b'O', b'K', b'!', ..] => Some(A)
    [b'B', b'O', b'K', b'!', ..] => Some(B)
    _ => None
  }
}

///|
/// A failed handoff returns to the independent Web Rescue application.
/// Never try an unconfirmed slot without durably consuming its request.
#export_name("openlepus_boot")
pub fn boot() -> Int32 {
  guard media_open() == 1 else { return 0 }
  defer media_close()
  guard boot_sector(0) is Some(mbr) &&
    boot_sector(@rescue.LAYOUT_SECTOR) is Some(marker) &&
    @rescue.supported(mbr, marker) else {
    return 0
  }
  guard boot_sector(@rescue.CONFIRMED_SECTOR) is Some(confirmed) &&
    boot_slot(confirmed) is Some(good) &&
    boot_sector(@rescue.TRIAL_SECTOR) is Some(pending) else {
    return 0
  }
  if pending[:4] != b"\x00\x00\x00\x00"[:] && consume_boot_request() == 0 {
    if pending[:4] == b"ROK!"[:] {
      return 0
    }
    if boot_slot(pending) is Some(other) && other != good {
      start_boot_slot(other.index(), 1)
    }
  }
  start_boot_slot(good.index(), 0)
  0
}
