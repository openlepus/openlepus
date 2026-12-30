///|
/// Only an attempted boot with the exact receipt consumed by U-Boot can be
/// confirmed. Never infer an installation from a working control plane.
fn confirmation(
  records : Bytes,
  boot_id : String,
  slot~ : @rescue.CompactSlot = A,
) -> Bytes? {
  if records.length() == 1024 && records[:8] == b"OLR3SD02"[:] {
    let receipt = records[:512].to_owned()
    let digest = @sha2.hash(receipt, kind=Sha256)
    guard @hex.encode(digest) == boot_id &&
      slot.decode(receipt, records[512:].to_owned(), digest) is Some(record) &&
      record.state == Attempted else {
      return None
    }
    return Some(b"OLR3GOOD" + records[520:].to_owned())
  }
  guard slot == A &&
    records.length() == 1024 &&
    records[:8] == b"OLR3SD01"[:] &&
    records[512:520] == b"OLR3TRIE"[:] &&
    records[8:512] == records[520:] &&
    records[40:512] == Bytes::make(472, 0)[:] &&
    records[8:40] != Bytes::make(32, 0)[:] &&
    @hex.encode(records[8:40]) == boot_id else {
    return None
  }
  Some(b"OLR3GOOD" + records[520:].to_owned())
}

///|
fn trial_location(id : String) -> (@rescue.CompactSlot, String) {
  // Existing single-slot media pass the plain digest for p9.
  if id.has_prefix("b-") {
    (B, id[2:].to_owned())
  } else if id.has_prefix("a-") {
    (A, id[2:].to_owned())
  } else {
    (A, id)
  }
}

///|
fn trial_offset(
  slot : @rescue.CompactSlot,
  start : String,
  size : String,
  mounted : Bool,
) -> Int64? {
  let (root, receipt) = match slot {
    A => (229376, 90112)
    B => (294912, 90114)
  }
  guard mounted &&
    start == root.to_string() &&
    size == "32768" &&
    slot.contains(Root, root, 32768) &&
    slot.contains(Receipt, receipt, 1) &&
    slot.contains(Selection, receipt + 1, 1) else {
    return None
  }
  Some((receipt - 90112).to_int64() * 512L)
}

///|
async fn confirm_compact(trial : String) -> Unit {
  let (slot, id) = trial_location(trial)
  let root = match slot {
    A => "/sys/class/block/mmcblk0p9/"
    B => "/sys/class/block/mmcblk0p11/"
  }
  let root_dev = @fs.read_text(root + "dev").trim().to_owned()
  let mounted = @fs.read_text("/proc/self/mountinfo")
    .split("\n")
    .any(line => {
      line.contains(" " + root_dev + " / / ro,") &&
      line.contains(" - squashfs ")
    })
  let sys = "/sys/class/block/mmcblk0p6/"
  let device = "/dev/mmcblk0p6"
  guard @fs.exists("/etc/tf-local") &&
    @fs.kind(device, follow_symlink=false) is BlockDevice &&
    @fs.read_text(sys + "start").trim() == "90112" &&
    @fs.read_text(sys + "size").trim() == "40960" &&
    @fs.read_text(sys + "uevent")
    .split("\n")
    .to_array()
    .contains("PARTNAME=install") else {
    fail("unexpected Compact trial medium")
  }
  guard trial_offset(
      slot,
      @fs.read_text(root + "start").trim().to_owned(),
      @fs.read_text(root + "size").trim().to_owned(),
      mounted,
    )
    is Some(offset) else {
    fail("unexpected Compact trial root")
  }
  let file = @fs.open(device, mode=ReadWrite, create_mode=OpenExisting)
  defer file.close()
  let records = file.at(offset).read_exactly(1024)
  guard confirmation(records, id, slot~) is Some(next) else {
    fail("unmatched Compact trial")
  }
  let factory = trial != id
  guard factory == (records[:8] == b"OLR3SD02"[:]) &&
    (!factory || uptime() < @model.SYSTEM_TRIAL_SECONDS) else {
    fail("unexpected or expired Compact trial")
  }
  let selection = offset + 512L
  guard write_selection(file.fd(), next, 512UL, selection) == 512L else {
    fail("Compact selection write failed")
  }
  file.sync()
  guard file.at(selection).read_exactly(512) == next else {
    fail("Compact confirmation readback")
  }
  if factory {
    @router.publish(SystemConfirmed)
  }
}

///|
/// Linux AArch64 uses 64-bit ssize_t and off_t. FileView rejects positioned
/// writes on block devices. Borrow the open partition and immutable sector
/// for this single write, then return to async fsync and readback.
#borrow(fd, data)
extern "C" fn write_selection(
  fd : @types.Fd,
  data : Bytes,
  size : UInt64,
  offset : Int64,
) -> Int64 = "pwrite"
