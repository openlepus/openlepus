///|
priv struct Destination {
  mut slot : @rescue.CompactSlot
  mut receipt : Bytes
  mut root_offset : Int32
}

///|
fn Destination::new() -> Destination {
  { slot: A, receipt: b"", root_offset: 0, }
}

///|
fn Stream::component_sector(
  self : Stream,
  sector : Int32,
  size : Int32,
) -> Int32? {
  guard size <= 16 * 1024 * 1024 else { return None }
  if sector == 1 {
    Some(self.dest.slot.fit_sector())
  } else if sector == self.dest.root_offset {
    Some(self.dest.slot.root_sector())
  } else {
    None
  }
}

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
  guard (lba is (90112 | 90113) || (DUAL && lba is (90114 | 90115))) &&
    record.length() == @rescue.SECTOR_BYTES else {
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
  replace : Bool,
) -> Int32 = "compact_write"

///|
// No pump between inspecting and writing this checked block.
fn write_chunk(lba : Int32, pos : Int32, count : Int32) -> Int32 {
  match compact_chunk(lba, pos, count, false, DUAL) {
    0 => 0
    1 => compact_chunk(lba, pos, count, true, DUAL)
    _ => -1
  }
}

///|
/// Recompute the inactive destination before the first write and before
/// publishing. A stale upload must not retire a newly confirmed selection.
fn Stream::destination(
  self : Stream,
) -> (@rescue.CompactSlot, Int32, @rescue.CompactRecord)? {
  guard compact_pair() is Some((a, b)) else { return None }
  let (baseline, generation) = @rescue.compact_baseline(a, b)
  guard generation < 0x3fffffff &&
    baseline.target(self.action, a.state != Pending && b.state != Pending)
    is Some(target) else {
    return None
  }
  let next = generation + 1
  let old = if target == A { a } else { b }
  if self.dest.receipt.length() != 0 {
    guard self.dest.slot == target &&
      self.dest.receipt[8:12] is [i32le(seq)] &&
      seq == next else {
      return None
    }
  }
  Some((target, next, old))
}

///|
fn Stream::prepare_target(
  self : Stream,
  cursor : @rescue.StreamCursor,
) -> Int32 {
  let media = compact_probe()
  let blank = Bytes::make(512, 0)
  if DUAL {
    guard media.action() == Some(self.action) &&
      self.destination() is Some((target, next, old)) else {
      return 4
    }
    self.dest.slot = target
    let start = @rescue.SIGNATURE_BYTES
    let manifest = digest(start, self.used - start)
    let header = staged(start, 512)
    guard header.length() == 512 && manifest.length() == 32 else { return 2 }
    self.dest.receipt = target.receipt(next, header, manifest)
    // Only an interrupted request is pinned. An attempted trial may be
    // replaced after fallback, even if the failed package cannot boot.
    if old.generation == next &&
      old.state == Unavailable &&
      read_record(target.receipt_sector()) != self.dest.receipt {
      return 4
    }
  } else {
    guard self.action == Install &&
      media == Incomplete &&
      read_record(90113) == blank else {
      return 4
    }
    self.dest.receipt = compact_receipt()
  }
  let receipt = read_record(self.dest.slot.receipt_sector())
  guard receipt.length() == 512 &&
    (DUAL || receipt == blank || receipt == self.dest.receipt) else {
    return 4
  }
  self.dest.root_offset = cursor.plan.root_offset() / 512
  if receipt == blank {
    for base in [self.dest.slot.fit_sector(), self.dest.slot.root_sector()] {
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
    let base = self.dest.slot.receipt_sector()
    let blank = Bytes::make(512, 0)
    if DUAL {
      guard self.destination() is Some((_, _, old)) else { return 5 }
      if old.state != Unavailable && write_record(base + 1, blank) != 0 {
        return 5
      }
    }
    if read_record(base) != self.dest.receipt &&
      write_record(base, self.dest.receipt) != 0 {
      return 5
    }
  }
  let first = offset / 512
  let end = first + self.used / 512
  let fit = first.max(1)
  if fit < self.dest.root_offset && fit < end {
    let count = end.min(self.dest.root_offset) - fit
    let lba = self.dest.slot.fit_sector() + fit - 1
    guard self.dest.slot.contains(Fit, lba, count) &&
      write_chunk(lba, fit - first, count) == 0 else {
      return 5
    }
  }
  let root = first.max(self.dest.root_offset)
  if root < end {
    let lba = self.dest.slot.root_sector() + root - self.dest.root_offset
    guard self.dest.slot.contains(Root, lba, end - root) &&
      write_chunk(lba, root - first, end - root) == 0 else {
      return 5
    }
  }
  0
}

///|
fn Stream::activate(self : Stream) -> Bool {
  let base = self.dest.slot.receipt_sector()
  guard read_record(base) == self.dest.receipt &&
    read_record(base + 1) == Bytes::make(512, 0) else {
    return false
  }
  let id = if DUAL {
    guard self.destination() is Some(_) else { return false }
    let out = FixedArray::make(32, b'\x00')
    guard media_digest(base, 1, out) == 0 else { return false }
    Bytes::from_array(out[:])
  } else {
    expected_manifest
  }
  write_record(base + 1, b"OLR3PEND" + id + Bytes::make(472, 0)) == 0
}

///|
/// Factory media accept other BPI-R3 builds. Private single-slot kits
/// remain pinned to their matching manifest.
fn valid_manifest(size : Int32) -> Bool {
  let reserved = @rescue.SIGNATURE_BYTES
  staged(0, reserved) == Bytes::make(reserved, 0) &&
  (DUAL || digest(reserved, size) == expected_manifest)
}
