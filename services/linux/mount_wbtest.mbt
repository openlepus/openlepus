///|
test "an existing PID 1 mount is reused only at the expected path and with its restrictions" {
  let spec : FileSystem = Devtmpfs
  let existing = "devtmpfs /dev devtmpfs rw,nosuid,relatime 0 0\n"
  assert_true(spec.mounted("/dev", existing))
  assert_false(spec.mounted("/dev", "devtmpfs /dev2 devtmpfs rw,nosuid 0 0\n"))
  assert_false(spec.mounted("/dev", ""))
  for
    table in [
      existing + existing,
      "devtmpfs /dev devtmpfs rw 0 0\n",
      "tmpfs /dev tmpfs rw,nosuid 0 0\n",
      "devtmpfs /dev tmpfs rw,nosuid 0 0\n",
    ] {
    try spec.mounted("/dev", table) catch {
      _ => ()
    } noraise {
      _ => fail("adopted unexpected /dev")
    }
  }
}

///|
test "read-only state remains readable and data cannot lose its mount restrictions" {
  let settings : FileSystem = Ext4("/dev/vda2", restricted=false)
  let data : FileSystem = Ext4("/dev/vda1", restricted=true)
  assert_true(settings.mounted("/state", "/dev/vda2 /state ext4 ro 0 0"))
  assert_true(
    data.mounted(
      "/data", "/dev/vda1 /data ext4 ro,nosuid,noexec,nodev,noatime 0 0",
    ),
  )
  for
    flags in [
      "rw,noexec,nodev,noatime", "rw,nosuid,nodev,noatime", "rw,nosuid,noexec,noatime",
      "rw,nosuid,noexec,nodev,relatime",
    ] {
    try data.mounted("/data", "/dev/vda1 /data ext4 \{flags} 0 0") catch {
      _ => ()
    } noraise {
      _ => fail("missing mount restriction")
    }
  }
}
