///|
extern "C" fn begin_scan(
  action : Int32,
  slot : Int32,
  prefix : Int32,
  size : Int32,
) -> Int32 = "stream_prepare"

///|
extern "C" fn write_block(sector : Int32, size : Int32) -> Int32 = "stream_store"

///|
fn Stream::prepare_stream(
  self : Stream,
  action : Int32,
  slot : Int32,
  prefix : Int32,
  size : Int32,
) -> Int32 {
  finish_scan(begin_scan(action, slot, prefix, size), size, self.pump)
}

///|
const COMPACT = false

///|
fn Stream::prepare_target(
  self : Stream,
  cursor : @rescue.StreamCursor,
) -> Int32 {
  self.slot = if self.action == Install {
    @rescue.SLOT_A_SECTOR
  } else {
    repair_target()
  }
  guard (
      self.slot == @rescue.SLOT_A_SECTOR ||
      (self.action == Repair && self.slot == @rescue.SLOT_B_SECTOR)
    ) &&
    self.prepare_stream(
      operation_id(self.action),
      self.slot,
      self.used,
      cursor.plan.payload,
    ) ==
    0 else {
    return 4
  }
  0
}

///|
fn Stream::store_chunk(self : Stream, offset : Int32) -> Int32 {
  // Delay even the receipt until the first authenticated block matches.
  if offset == 0 && self.action == Install {
    // A failed flush or readback can still leave a receipt on disk.
    self.receipt_attempted = true
    guard store(Receipt, self.slot, 0) else { return 5 }
  }
  let sector = self.slot + offset / @rescue.SECTOR_BYTES
  guard write_block(sector, self.used) == 0 else { return 5 }
  0
}

///|
fn Stream::activate(self : Stream) -> Bool {
  commit(self.action, self.slot, None)
}
