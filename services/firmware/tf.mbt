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
  let sys = @linux.R3_STATE_SYS
  guard @linux.r3_state_partition(@fs.read_text(sys + "/uevent")) &&
    @fs.read_text(@linux.R3_MEDIA_TYPE).trim() == "SD" &&
    @linux.state_writable(
      @fs.read_text("/proc/self/fdinfo/\{fd}"),
      @fs.read_text("/proc/self/mountinfo"),
      device=(@linux.R3_STATE, @fs.read_text(sys + "/dev").trim().to_owned()),
    ) else {
    fail("expected writable TF state")
  }
  stage_reset("/proc/self/fd/\{fd}")
}
