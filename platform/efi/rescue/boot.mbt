// SPDX-License-Identifier: Apache-2.0

///|
extern "C" fn consume_boot_request() -> Int32 = "direct_boot_consume"

///|
extern "C" fn checking(slot : Int32, trial : Int32) -> Unit = "direct_boot_check"

///|
extern "C" fn failed(slot : Int32) -> Unit = "direct_boot_failed"

///|
#borrow(header)
extern "C" fn handoff(
  slot : Int32,
  trial : Int32,
  start : Int32,
  archive_sector : Int32,
  kernel : Int32,
  archive : Int32,
  header : Bytes,
) -> Int32 = "direct_boot_start"

///|
fn start_boot_slot(slot : Int32, trial : Int32) -> Unit {
  checking(slot, trial)
  defer failed(slot)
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
  ignore(
    handoff(
      slot,
      trial,
      start,
      start + offset,
      layout.kernel,
      layout.archive,
      header,
    ),
  )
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
