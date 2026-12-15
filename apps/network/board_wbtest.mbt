///|
test "the direct board accepts only a complete explicit mapping" {
  for (wan, lan) in [("eth0", "eth1"), ("eth1", "eth0")] {
    let ports = wired_ports(Some(wan), Some(lan))
    assert_eq(ports.wan, wan)
    assert_eq(ports.lan, lan)
    assert_true(ports.fixture is None)
  }
  for
    (wan, lan) in [
      (None, Some("eth1")),
      (Some("eth0"), None),
      (Some("eth1"), Some("eth1")),
      (Some("eth2"), Some("eth0")),
      (Some("wlan0"), Some("eth1")),
      (Some("eth0"), Some("lo")),
    ] {
    let rejected = try {
      ignore(wired_ports(wan, lan))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "only the firmware lab mounts a settings partition" {
  let board = device_board()
  assert_true(board.media is Direct)
  assert_eq(board.media.settings(), "/dev/vda")
  assert_true(board.radio is Absent)
  assert_true(board.station_probe is None)
  assert_true(board.store_fault is None)
  assert_true(board.lab_control is None)
  assert_eq(board.wired_window, 30)
  assert_true(lab_media(None, None) is Direct)
  for slot in ["A", "B", "R"] {
    let efi = lab_media(Some(slot), None)
    let uboot = lab_media(Some(slot), Some("uboot"))
    assert_true(efi is Efi && uboot is UBoot)
    assert_eq(efi.settings(), "/dev/vda2")
    assert_eq(uboot.settings(), "/dev/vda2")
  }
}

///|
test "recovery reuses matching state and data mounts and refuses conflicts" {
  let table =
    #|rootfs / rootfs rw 0 0
    #|/dev/vda1 /data ext4 rw,nodev,noexec 0 0
    #|/dev/vda2 /state ext4 rw 0 0
  assert_true(has_mount(table, "/dev/vda2", "/state"))
  assert_true(has_mount(table, "/dev/vda1", "/data"))
  assert_false(has_mount("rootfs / rootfs rw 0 0", "/dev/vda", "/state"))
  for
    row in [
      table, "/dev/vda /state tmpfs rw 0 0", "/dev/vda /state ext4 rw 0 0\n/dev/vda /state ext4 rw 0 0",
    ] {
    try has_mount(row, "/dev/vda", "/state") catch {
      _ => ()
    } noraise {
      _ => fail("unexpected mount allowed")
    }
  }
}

///|
test "wired policy stays independent of radio and origin across settings changes" {
  let direct = wired_ports(Some("eth1"), Some("eth0"))
  let lab = lab_ports("eth1", "eth0")
  assert_true(direct.dns_records().is_empty())
  assert_true(lab.dns_records().contains("--host-record=origin.test,192.0.2.1"))
  let initial = @model.Settings::initial()
  let changed = {
    ..initial,
    lan: "10.42.1.1",
    first: "10.42.1.100",
    last: "10.42.1.150",
    allow_http: false,
  }
  for s in [initial, changed, initial] {
    assert_true(s.problem() is None)
    let wired = direct.rules(s)
    let simulated = lab.rules(s)
    for rules in [wired, simulated] {
      assert_true(
        rules.contains(
          "iifname \"eth0\" ip daddr \{s.lan} tcp dport { 53, 443 } accept",
        ),
      )
      assert_true(rules.contains("iifname \"eth0\" oifname \"eth1\""))
      assert_eq(rules.contains("tcp dport 80 reject"), !s.allow_http)
    }
    for marker in ["wlan0", "10.43.", "192.0.2.1"] {
      assert_false(wired.contains(marker))
      assert_true(simulated.contains(marker))
    }
  }
}
