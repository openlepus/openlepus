///|
const COMPACT = true

///|
#borrow(record)
extern "C" fn write_sectors(
  lba : Int32,
  count : Int32,
  record : Bytes,
) -> Int32 = "media_write"

///|
fn write_record(lba : Int32, record : Bytes) -> Int32 {
  guard lba is (90112 | 90113) && record.length() == @rescue.SECTOR_BYTES else {
    return -1
  }
  write_sectors(lba, 1, record)
}

///|
extern "C" fn compact_chunk(
  lba : Int32,
  pos : Int32,
  count : Int32,
  commit : Bool,
) -> Int32 = "compact_write"

///|
// No pump between inspecting and writing this checked block.
fn write_chunk(lba : Int32, pos : Int32, count : Int32) -> Int32 {
  match compact_chunk(lba, pos, count, false) {
    0 => 0
    1 => compact_chunk(lba, pos, count, true)
    _ => -1
  }
}

///|
fn read_record(lba : Int32) -> Bytes {
  let buf = FixedArray::make(512, b'\x00')
  if sector(lba, buf) == 0 {
    Bytes::from_array(buf[:])
  } else {
    b""
  }
}

///|
fn Stream::prepare_target(
  self : Stream,
  cursor : @rescue.StreamCursor,
) -> Int32 {
  guard self.action == Install && compact_probe() == Incomplete else {
    return 4
  }
  let receipt = read_record(90112)
  let blank = Bytes::make(512, 0)
  guard read_record(90113) == blank &&
    (receipt == blank || receipt == compact_receipt()) else {
    return 4
  }
  // The slot field holds the first archive sector in the incoming payload.
  self.slot = cursor.plan.root_offset() / 512
  if receipt == blank {
    for base in [131072, 229376] {
      for pos = 0; pos < 32768; pos = pos + 256 {
        (self.pump)()
        let out = FixedArray::make(32, b'\x00')
        guard media_digest(base + pos, 256, out) == 0 &&
          Bytes::from_array(out[:]) == zero_block else {
          return 4
        }
      }
    }
  }
  0
}

///|
fn compact_receipt() -> Bytes {
  b"OLR3SD01" + expected_manifest + Bytes::make(472, 0)
}

///|
fn Stream::store_chunk(self : Stream, offset : Int32) -> Int32 {
  if offset == 0 {
    self.receipt_attempted = true
    if read_record(90112) != compact_receipt() &&
      write_record(90112, compact_receipt()) != 0 {
      return 5
    }
  }
  let first = offset / 512
  let end = first + self.used / 512
  let fit = first.max(1)
  if fit < self.slot && fit < end {
    let count = end.min(self.slot) - fit
    let lba = 131072 + fit - 1
    guard @rescue.CompactRegion::Fit.contains(lba, count) &&
      write_chunk(lba, fit - first, count) == 0 else {
      return 5
    }
  }
  let root = first.max(self.slot)
  if root < end {
    let lba = 229376 + root - self.slot
    guard @rescue.CompactRegion::Root.contains(lba, end - root) &&
      write_chunk(lba, root - first, end - root) == 0 else {
      return 5
    }
  }
  0
}

///|
fn Stream::activate(self : Stream) -> Bool {
  self.action == Install &&
  read_record(90112) == compact_receipt() &&
  read_record(90113) == Bytes::make(512, 0) &&
  write_record(90113, b"OLR3PEND" + expected_manifest + Bytes::make(472, 0)) ==
  0
}

///|
/// Compact reserves the OLUP prefix so the Web reader and block table
/// retain their offsets. Only the matching build may populate this card.
fn valid_manifest(size : Int32) -> Bool {
  let reserved = @rescue.SIGNATURE_BYTES
  staged(0, reserved) == Bytes::make(reserved, 0) &&
  digest(reserved, size) == expected_manifest
}
