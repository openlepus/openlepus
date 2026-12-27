///|
/// The Compact SD layout is shared by the mount owner and reset verifier.
/// Preserve the exact partition identity even on a host with multiple disks.
pub const R3_STATE = "/dev/mmcblk0p8"

///|
pub const R3_STATE_SYS = "/sys/class/block/mmcblk0p8"

///|
pub const R3_MEDIA_TYPE = "/sys/class/block/mmcblk0/device/type"

///|
pub fn r3_state_partition(uevent : String) -> Bool {
  let lines = uevent.split("\n").to_array()
  lines.contains("PARTNAME=state") &&
  lines.contains("PARTN=8") &&
  lines.contains("DEVNAME=mmcblk0p8")
}
