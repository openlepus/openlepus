///|
#borrow(fd)
extern "C" fn pin_tf(fd : @types.Fd) -> Int32 = "dup"

///|
/// Do not mount or repair anything from the Web process. Require the
/// controller's exact SD volume and keep it pinned through publication.
async fn stage_tf_reset() -> Unit {
  let directory = @fs.open("/state", mode=ReadOnly)
  defer directory.close()
  let fd = pin_tf(directory.fd())
  guard fd >= 0 else { fail("cannot pin TF volume") }
  defer ignore(@linux.close_fd(fd))
  let sys = "/sys/class/block/mmcblk0p8"
  let meta = @fs.read_text(sys + "/uevent").split("\n").to_array()
  guard meta.contains("PARTNAME=state") &&
    meta.contains("PARTN=8") &&
    meta.contains("DEVNAME=mmcblk0p8") &&
    @fs.read_text("/sys/class/block/mmcblk0/device/type").trim() == "SD" &&
    @linux.state_writable(
      @fs.read_text("/proc/self/fdinfo/\{fd}"),
      @fs.read_text("/proc/self/mountinfo"),
      device=("/dev/mmcblk0p8", @fs.read_text(sys + "/dev").trim().to_owned()),
    ) else {
    fail("expected writable TF state")
  }
  stage_reset("/proc/self/fd/\{fd}")
}
