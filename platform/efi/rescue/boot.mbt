// SPDX-License-Identifier: Apache-2.0

///|
extern "C" fn consume_boot_request() -> Int32 = "direct_boot_consume"

///|
extern "C" fn start_boot_slot(slot : Int32, trial : Int32) -> Int32 = "direct_boot_start"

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
      ignore(start_boot_slot(other.index(), 1))
    }
  }
  ignore(start_boot_slot(good.index(), 0))
  0
}
