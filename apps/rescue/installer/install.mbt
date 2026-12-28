///|
extern "C" fn bind_target(
  slot : Int32,
  prefix : Int32,
  payload : Int32,
) -> Int32 = "bind_target"

///|
extern "C" fn match_device() -> Int32 = "match_device"

///|
extern "C" fn match_receipt() -> Int32 = "match_receipt"

///|
fn begin_prepare(
  action : @rescue.Operation,
  slot : Int32,
  prefix : Int32,
  payload : Int32,
) -> Int32 {
  guard bind_target(slot, prefix, payload) == 0 else { return -1 }
  match action {
    Repair => match_device()
    Install =>
      match match_receipt() {
        0 => 1
        1 => 2
        _ => -1
      }
  }
}

///|
extern "C" fn scan_accept() -> Unit = "scan_accept"

///|
let scan_digest : FixedArray[Byte] = FixedArray::make(32, 0)

///|
#borrow(out)
extern "C" fn scan_block(
  sector : Int32,
  count : Int32,
  source : Int32,
  offset : Int32,
  out : FixedArray[Byte],
) -> Int32 = "media_scan_block"

///|
// These tags select fixed native resources, never caller-supplied pointers.
priv enum ScanSource {
  Blank
  PartitionTable
  Marker
  Receipt
  Identity
  Filesystems
  Image
  SignedBlock
}

///|
// Match enum source in install.c. Offsets are bytes in the staged package.
fn ScanSource::check(
  self : ScanSource,
  pos : Int32,
  count : Int32,
  offset~ : Int32 = 0,
) -> Bool {
  let id = match self {
    Blank => 0
    PartitionTable => 1
    Marker => 2
    Receipt => 3
    Identity => 4
    Filesystems => 5
    Image => 6
    SignedBlock => 7
  }
  match scan_block(pos, count, id, offset, scan_digest) {
    0 => ()
    1 =>
      if !(self is SignedBlock) ||
        staged(offset, 32) != Bytes::from_array(scan_digest[:]) {
        return false
      }
    _ => return false
  }
  scan_accept()
  true
}

///|
// Only a matching receipt permits nonzero sectors. Cover the complete
// first block, including both boot records and gaps between seed regions.
fn scan_range(
  pos : Int32,
  sectors : Int32,
  resuming : Bool,
  payload : Int32,
  streamed : Bool,
) -> Bool {
  guard resuming else { return Blank.check(pos, sectors) }
  if pos == 0 {
    let after_receipt = @rescue.RECEIPT_SECTOR + 1
    return PartitionTable.check(0, 1) &&
      Blank.check(1, @rescue.LAYOUT_SECTOR - 1) &&
      Marker.check(@rescue.LAYOUT_SECTOR, 1) &&
      Receipt.check(@rescue.RECEIPT_SECTOR, 1) &&
      Blank.check(after_receipt, 128 - after_receipt) &&
      Identity.check(128, 128)
  }
  if pos < 2048 {
    return Blank.check(pos, sectors)
  }
  if pos < @rescue.SLOT_A_SECTOR {
    return Filesystems.check(pos, sectors)
  }
  let offset = (pos - @rescue.SLOT_A_SECTOR) * @rescue.SECTOR_BYTES
  guard offset < payload else { return Blank.check(pos, sectors) }
  let count = @rescue.block_size(payload, offset) / @rescue.SECTOR_BYTES
  let matches = if streamed {
    let hash = @rescue.SIGNED_HEADER_BYTES + offset / @rescue.BLOCK_BYTES * 32
    SignedBlock.check(pos, count, offset=hash)
  } else {
    Image.check(pos, count, offset=@rescue.SIGNATURE_BYTES + offset)
  }
  // Even the tail following a short final payload block must be blank.
  matches && (count == sectors || Blank.check(pos + count, sectors - count))
}

///|
/// Yield before each MiB, including the first, for streamed installs.
fn finish_scan(
  status : Int32,
  payload : Int32,
  streamed : Bool,
  pump : () -> Unit,
) -> Int32 {
  if status <= 0 {
    return status
  }
  let sectors = @rescue.BLOCK_BYTES / @rescue.SECTOR_BYTES
  for pos = 0; pos < @rescue.DIRECT_SECTORS; pos = pos + sectors {
    if pos % (8 * sectors) == 0 {
      pump()
    }
    if !scan_range(pos, sectors, status == 2, payload, streamed) {
      return -1
    }
  }
  0
}

///|
fn prepare(mode : @rescue.Operation, size : Int32) -> Int32 {
  finish_scan(begin_prepare(mode, 0, 0, 0), size, false, () => ())
}

///|
extern "C" fn store_image(lba : Int32, offset : Int32, size : Int32) -> Int32 = "store_image"

///|
fn store_payload(slot : Int32, size : Int32) -> Bool {
  guard size > 0 && size % @rescue.SECTOR_BYTES == 0 else { return false }
  for offset = 0; offset < size; offset = offset + @rescue.BLOCK_BYTES {
    guard store_image(slot, offset, @rescue.block_size(size, offset)) == 0 else {
      return false
    }
  }
  true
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
    Image => return store_payload(slot, size)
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
    guard prepare(operation, size) == 0 else { return 4 }
    guard verified() else { return 5 }
    guard commit(operation, @rescue.SLOT_A_SECTOR, Some(size)) else { return 5 }
  } else {
    let next = repair_target()
    guard next != 0 else { return 4 }
    guard prepare(operation, size) == 0 else { return 4 }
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
