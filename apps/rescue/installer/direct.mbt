///|
priv struct Destination {
  mut slot : Int32
}

///|
fn Destination::new() -> Destination {
  { slot: 0, }
}

///|
fn Stream::component_sector(
  self : Stream,
  sector : Int32,
  size : Int32,
) -> Int32? {
  guard self.cursor is Some(cursor) &&
    sector >= 0 &&
    sector <= cursor.plan.payload / @rescue.SECTOR_BYTES &&
    size <= cursor.plan.payload - sector * @rescue.SECTOR_BYTES else {
    return None
  }
  Some(self.dest.slot + sector)
}

///|
extern "C" fn write_block(sector : Int32, size : Int32) -> Int32 = "stream_store"

///|
const COMPACT = false

///|
fn Stream::prepare_target(
  self : Stream,
  cursor : @rescue.StreamCursor,
) -> Int32 {
  self.dest.slot = if self.action == Install {
    @rescue.SLOT_A_SECTOR
  } else {
    repair_target()
  }
  // StreamCursor already derived the prefix from the authenticated
  // dimensions. Check the staged extent before opening the native write gate.
  let plan = cursor.plan
  guard (
      self.dest.slot == @rescue.SLOT_A_SECTOR ||
      (self.action == Repair && self.dest.slot == @rescue.SLOT_B_SECTOR)
    ) &&
    self.used == plan.prefix &&
    plan.payload > 0 &&
    plan.payload <= @rescue.MAX_PACKAGE_BYTES &&
    plan.payload % @rescue.SECTOR_BYTES == 0 else {
    return 4
  }
  let status = begin_prepare(
    self.action,
    self.dest.slot,
    plan.prefix,
    plan.payload,
  )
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
    guard store(Receipt, self.dest.slot, 0) else { return 5 }
  }
  let sector = self.dest.slot + offset / @rescue.SECTOR_BYTES
  guard write_block(sector, self.used) == 0 else { return 5 }
  0
}

///|
fn Stream::activate(self : Stream) -> Bool {
  commit(self.action, self.dest.slot, None)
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
