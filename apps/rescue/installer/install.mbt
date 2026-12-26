///|
extern "C" fn media_open() -> Int32 = "media_open"

///|
extern "C" fn media_close() -> Unit = "media_close"

///|
#borrow(buf)
extern "C" fn sector(lba : Int32, buf : FixedArray[Byte]) -> Int32 = "media_sector"

///|
#borrow(buf)
extern "C" fn copy(
  offset : Int32,
  buf : FixedArray[Byte],
  size : Int32,
) -> Int32 = "stage_copy"

///|
#borrow(buf)
extern "C" fn hash(
  offset : Int32,
  size : Int32,
  buf : FixedArray[Byte],
) -> Int32 = "stage_hash"

///|
extern "C" fn begin_prepare(mode : Int32) -> Int32 = "media_prepare"

///|
extern "C" fn scan_block(sector : Int32, authenticated : Int32) -> Int32 = "media_scan_block"

///|
/// Only a matching receipt permits resuming authenticated payload blocks.
/// Yield before each MiB, including the first, for streamed installs.
fn finish_scan(status : Int32, payload : Int32, pump : () -> Unit) -> Int32 {
  if status <= 0 {
    return status
  }
  let sectors = @rescue.BLOCK_BYTES / @rescue.SECTOR_BYTES
  for pos = 0; pos < @rescue.DIRECT_SECTORS; pos = pos + sectors {
    if pos % (8 * sectors) == 0 {
      pump()
    }
    let offset = (pos - @rescue.SLOT_A_SECTOR) * @rescue.SECTOR_BYTES
    let count = if status == 2 && offset >= 0 && offset < payload {
      @rescue.block_size(payload, offset) / @rescue.SECTOR_BYTES
    } else {
      0
    }
    if scan_block(pos, count) != 0 {
      return -1
    }
  }
  0
}

///|
fn prepare(mode : Int32) -> Int32 {
  finish_scan(begin_prepare(mode), 0, () => ())
}

///|
/// Operation identifiers in platform/efi/rescue/install.c and the media fixture.
fn operation_id(operation : @rescue.Operation) -> Int32 {
  match operation {
    Install => 1
    Repair => 2
  }
}

///|
extern "C" fn media_store(part : Int32, lba : Int32, size : Int32) -> Int32 = "media_store"

///|
/// Keep the part numbers, LBAs and sizes required by the media_store ABI
/// in platform/efi/rescue/install.c together, including the fixture fault IDs.
fn store(part : @rescue.WriteStep, slot : Int32, size : Int32) -> Bool {
  let sector = @rescue.SECTOR_BYTES
  let (id, lba, size) = match part {
    Receipt => (1, @rescue.RECEIPT_SECTOR, sector)
    Identity => (2, 128, 65536)
    Filesystems => (3, 2048, 48 * 1024 * 1024)
    Image => (4, slot, size)
    Marker => (5, @rescue.LAYOUT_SECTOR, sector)
    PartitionTable => (6, 0, sector)
    Activate => (7, @rescue.CONFIRMED_SECTOR, sector)
    Complete | Failed => return false
    TrySlot => {
      let id = match slot {
        @rescue.SLOT_A_SECTOR => 7
        @rescue.SLOT_B_SECTOR => 8
        _ => return false
      }
      (id, @rescue.TRIAL_SECTOR, sector)
    }
  }
  media_store(id, lba, size) == 0
}

///|
/// A staged image is written as part of this plan. For a stream the
/// caller has already verified the blocks and both components on disk.
fn commit(
  operation : @rescue.Operation,
  slot : Int32,
  image_size : Int32?,
) -> Bool {
  let streamed = image_size is None
  for step = operation.first_write(streamed~) {
    match step {
      Failed => return false
      Complete => return true
      _ => {
        let ok = store(step, slot, image_size.unwrap_or(0))
        continue operation.after_write(step, streamed~, ok~)
      }
    }
  }
}

///|
fn digest(start : Int32, size : Int32) -> Bytes {
  let tmp = FixedArray::make(32, b'\x00')
  guard hash(start, size, tmp) == 0 else { return b"" }
  Bytes::from_array(tmp[:])
}

///|
fn verify(length : Int32) -> Bool {
  let kernel = @rescue.SIGNED_HEADER_BYTES
  guard length >= kernel + 2 * @rescue.SECTOR_BYTES &&
    length <= @rescue.MAX_PACKAGE_BYTES else {
    return false
  }
  let raw = FixedArray::make(kernel + 2, b'\x00')
  guard copy(0, raw, raw.length()) == 0 &&
    raw[kernel] == b'M' &&
    raw[kernel + 1] == b'Z' else {
    return false
  }
  let header = Bytes::from_array(raw[@rescue.SIGNATURE_BYTES:kernel])
  guard @rescue.Bundle::parse(header, length) is Some(layout) else {
    return false
  }
  let key = @proton_rsa.PublicKey::parse(trust_anchor) catch {
    _ => return false
  }
  guard @proton_rsa.verify_pkcs1_sha256(
    key,
    digest(@rescue.SIGNATURE_BYTES, length - @rescue.SIGNATURE_BYTES),
    Bytes::from_array(raw[:@rescue.SIGNATURE_BYTES]),
  ) else {
    return false
  }
  digest(kernel, layout.kernel)[:] == header[32:64] &&
  digest(layout.archive_offset, layout.archive)[:] == header[64:96]
}

///|
/// Caller supplies the explicitly authorized operation, never disk offsets.
/// 1 provisions an empty lab board, 2 repairs only its inactive slot.
/// Result codes distinguish rejection before writing from an I/O failure.
pub fn apply(
  length : Int32,
  action : Int32,
  verified~ : () -> Bool = () => true,
) -> Int32 {
  let operation : @rescue.Operation = match action {
    1 => Install
    2 => Repair
    _ => return 1
  }
  guard verify(length) else { return 2 }
  guard media_open() == 1 else { return 3 }
  defer media_close()
  let size = length - @rescue.SIGNATURE_BYTES
  if operation == Install {
    guard prepare(operation_id(operation)) == 0 else { return 4 }
    guard verified() else { return 5 }
    guard commit(operation, @rescue.SLOT_A_SECTOR, Some(size)) else { return 5 }
  } else {
    let next = repair_target()
    guard next != 0 else { return 4 }
    guard prepare(operation_id(operation)) == 0 else { return 4 }
    guard verified() else { return 5 }
    guard commit(operation, next, Some(size)) else { return 5 }
  }
  0
}

///|
fn repair_target() -> Int32 {
  let buf = FixedArray::make(@rescue.SECTOR_BYTES, b'\x00')
  guard sector(0, buf) == 0 else { return 0 }
  let mbr = Bytes::from_array(buf[:])
  guard sector(@rescue.LAYOUT_SECTOR, buf) == 0 &&
    @rescue.supported(mbr, Bytes::from_array(buf[:])) &&
    sector(@rescue.TRIAL_SECTOR, buf) == 0 &&
    Bytes::from_array(buf[:]) == Bytes::make(@rescue.SECTOR_BYTES, 0) &&
    sector(@rescue.CONFIRMED_SECTOR, buf) == 0 else {
    return 0
  }
  let tag = Bytes::from_array(buf[:4])
  let next = if tag == b"AOK!" {
    @rescue.SLOT_B_SECTOR
  } else if tag == b"BOK!" {
    @rescue.SLOT_A_SECTOR
  } else {
    return 0
  }
  next
}
