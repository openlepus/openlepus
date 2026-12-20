///|
extern "C" fn fixture_open() -> Int32 = "openlepus_probe_fixture_open"

///|
extern "C" fn fixture_poweroff() -> Unit = "openlepus_probe_fixture_poweroff"

///|
/// Disposable QEMU initramfs fixture. It is not part of a device image.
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
