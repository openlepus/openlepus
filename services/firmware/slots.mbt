///|
priv enum BootRecord {
  Confirmed
  Trial
}

///|
fn BootRecord::offset(self : BootRecord) -> Int64 {
  let sector = match self {
    Confirmed => @rescue.CONFIRMED_SECTOR
    Trial => @rescue.TRIAL_SECTOR
  }
  (sector * @rescue.SECTOR_BYTES).to_int64()
}

///|
/// Both virt layouts reserve the first 49 MiB for data or EFI and state.
fn slot_offset(slot : @model.SystemSlot) -> Int64 {
  match slot {
    A => (@rescue.SLOT_A_SECTOR * @rescue.SECTOR_BYTES).to_int64()
    B => (@rescue.SLOT_B_SECTOR * @rescue.SECTOR_BYTES).to_int64()
  }
}

///|
fn slot_tag(slot : @model.SystemSlot) -> Bytes {
  match slot {
    A => b"AOK!"
    B => b"BOK!"
  }
}

///|
fn UpdateDisk::record(
  self : UpdateDisk,
  record : BootRecord,
  slot : @model.SystemSlot,
) -> Unit raise {
  let tag = slot_tag(slot)
  self.store(
    record.offset(),
    tag + Bytes::make(@rescue.SECTOR_BYTES - tag.length(), 0),
  )
}

///|
/// A manually requested EFI recovery must preserve the confirmed slot.
/// Retain the original fallback to A if both boot records were lost.
fn UpdateDisk::confirmed(self : UpdateDisk) -> @model.SystemSlot raise {
  let tag = self.bytes(BootRecord::Confirmed.offset(), 4)
  if tag == slot_tag(B) {
    return B
  }
  if tag != slot_tag(A) {
    self.record(Confirmed, A)
  }
  A
}
