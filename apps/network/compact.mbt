///|
/// Only an attempted boot with the exact receipt consumed by U-Boot can be
/// confirmed. Never infer an installation from a working control plane.
fn confirmation(records : Bytes, boot_id : String) -> Bytes? {
  guard records.length() == 1024 &&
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
async fn confirm_compact(id : String) -> Unit {
  let root_dev = @fs.read_text("/sys/class/block/mmcblk0p9/dev")
    .trim()
    .to_owned()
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
    .contains("PARTNAME=install") &&
    mounted else {
    fail("unexpected Compact trial medium")
  }
  let file = @fs.open(device, mode=ReadWrite, create_mode=OpenExisting)
  defer file.close()
  let records = file.at(0L).read_exactly(1024)
  guard confirmation(records, id) is Some(next) else {
    fail("unmatched Compact trial")
  }
  guard write_selection(file.fd(), next, 512UL, 512L) == 512L else {
    fail("Compact selection write failed")
  }
  file.sync()
  guard file.at(512L).read_exactly(512) == next else {
    fail("Compact confirmation readback")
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
