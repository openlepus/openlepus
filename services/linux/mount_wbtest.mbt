///|
test "only ext4 write denial retries once and preserves data restrictions" {
  let settings : FileSystem = Ext4("/dev/vda2", restricted=false)
  let data : FileSystem = Ext4("/dev/vda1", restricted=true)
  let restricted = MS_NOSUID | MS_NODEV | MS_NOEXEC | MS_NOATIME
  for
    (spec, first, second, expected, result) in [
      (settings, 0, 0, [0UL], 0),
      (settings, EROFS, 0, [0UL, MS_RDONLY], 0),
      (data, EACCES, EROFS, [restricted, restricted | MS_RDONLY], EROFS),
      (data, 5, 0, [restricted], 5),
      (
        SquashFS("/dev/vda4"),
        EACCES,
        0,
        [MS_RDONLY | MS_NOSUID | MS_NODEV | MS_NOEXEC],
        EACCES,
      ),
      (Devtmpfs, EACCES, 0, [MS_NOSUID], EACCES),
      (Proc, EROFS, 0, [MS_NOSUID], EROFS),
      (Sysfs, 0, 0, [MS_NOSUID], 0),
    ] {
    let calls = []
    let err = spec.mount(flags => {
      calls.push(flags)
      if calls.length() == 1 {
        first
      } else {
        second
      }
    })
    assert_eq(calls, expected)
    assert_eq(err, result)
  }
}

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

///|
test "a writable state mount must match both the TF path and device number" {
  let info = "mnt_id:\t42\n"
  let mount = "42 21 179:8 / /state rw,relatime - ext4 /dev/mmcblk0p8 rw\n"
  assert_true(state_writable(info, mount, device=("/dev/mmcblk0p8", "179:8")))
  for device in [("/dev/mmcblk0p8", "179:7"), ("/dev/vda", "179:8")] {
    assert_true(
      (Some(state_writable(info, mount, device~)) catch { _ => None }) is None,
    )
  }
}

///|
test "Live state stays on the pinned restricted RAM mount" {
  let info = "mnt_id:\t42\n"
  let mount = "42 21 0:28 / /state rw,nosuid,nodev,noexec - tmpfs openlepus-live rw,size=32768k\n"
  assert_true(state_writable(info, mount, live=true))
  for
    row in [
      mount.replace(old="nodev,", new=""),
      mount.replace(old="42 ", new="43 "),
      mount.replace(old="tmpfs", new="ext4"),
    ] {
    assert_true(
      (Some(state_writable(info, row, live=true)) catch { _ => None }) is None,
    )
  }
  assert_true((Some(state_writable(info, mount)) catch { _ => None }) is None)
}
