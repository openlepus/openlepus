///|
extern "C" fn mount_devices() -> Int32 = "openlepus_probe_fixture_mount"

///|
extern "C" fn usleep(us : UInt32) -> Int32 = "usleep"

///|
fn fixture_open() -> Int32 {
  guard mount_devices() == 0 else { return -1 }
  for _ in 0..<50 {
    let fd = try_open()
    if fd >= 0 {
      return fd
    }
    ignore(usleep(100000U))
  }
  -1
}

///|
extern "C" fn try_open() -> Int32 = "openlepus_probe_fixture_open"

///|
extern "C" fn reboot(command : Int32) -> Int32 = "reboot"

///|
extern "C" fn pause() -> Int32 = "pause"

///|
fn fixture_poweroff() -> Unit {
  ignore(reboot(0x4321fedc)) // RB_POWER_OFF
  for ;; {
    ignore(pause())
  }
}

///|
/// Disposable QEMU SquashFS fixture. It is not part of a device image.
async fn main {
  let fd = fixture_open()
  if fd < 0 {
    println("MEDIA-PROBE:fixture-open-failed")
    fixture_poweroff()
    return
  }
  let result = @media_probe.inspect(
    fd,
    full=@env.get_env_var("OPENLEPUS_MEDIA_FULL") == Some("1"),
    interactive=@env.get_env_var("OPENLEPUS_MEDIA_INTERACTIVE") == Some("1"),
  )
  ignore(@linux.close_fd(fd))
  println("MEDIA-PROBE:" + result.code())
  fixture_poweroff()
}
