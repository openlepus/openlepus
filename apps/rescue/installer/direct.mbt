///|
extern "C" fn write_block(sector : Int32, size : Int32) -> Int32 = "stream_store"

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
  // StreamCursor already derived the prefix from the authenticated
  // dimensions. Check the staged extent before opening the native write gate.
  let plan = cursor.plan
  guard (
      self.slot == @rescue.SLOT_A_SECTOR ||
      (self.action == Repair && self.slot == @rescue.SLOT_B_SECTOR)
    ) &&
    self.used == plan.prefix &&
    plan.payload > 0 &&
    plan.payload <= @rescue.MAX_PACKAGE_BYTES &&
    plan.payload % @rescue.SECTOR_BYTES == 0 else {
    return 4
  }
  let status = begin_prepare(self.action, self.slot, plan.prefix, plan.payload)
  guard finish_scan(status, plan.payload, true, self.pump) == 0 else {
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

///|
fn valid_manifest(size : Int32) -> Bool {
  let key = @proton_rsa.PublicKey::parse(trust_anchor) catch {
    _ => return false
  }
  @proton_rsa.verify_pkcs1_sha256(
    key,
    digest(@rescue.SIGNATURE_BYTES, size),
    staged(0, @rescue.SIGNATURE_BYTES),
  )
}
