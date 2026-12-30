///|
test "the direct board accepts only a complete explicit mapping" {
  for
    (wan, lan) in [
      ("eth0", "eth1"),
      ("eth1", "eth0"),
      ("wan", "lan0"),
      ("wan", "br-lan"),
    ] {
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
      (Some("wan"), Some("eth0")),
      (Some("eth0"), Some("lan0")),
      (Some("lan0"), Some("wan")),
      (Some("wan"), Some("lan1")),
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
test "the R3 uses the dedicated microSD state partition" {
  let board = device_board(wan=Some("wan"), lan=Some("lan0"))
  assert_true(board.media is BpiR3Sd)
  assert_eq(board.media.settings(), "/dev/mmcblk0p8")
  let part = "DEVNAME=mmcblk0p8\nPARTN=8\n"
  assert_true(@linux.r3_state_partition(part + "PARTNAME=state\n"))
  assert_false(@linux.r3_state_partition(part + "PARTNAME=state-old\n"))
  assert_false(
    @linux.r3_state_partition("DEVNAME=mmcblk1p8\nPARTN=8\nPARTNAME=state\n"),
  )
  assert_false(
    @linux.r3_state_partition("DEVNAME=mmcblk0p8\nPARTN=1\nPARTNAME=state\n"),
  )
}

///|
test "virt media keep independent direct and firmware settings paths" {
  let board = device_board(wan=Some("eth1"), lan=Some("eth0"))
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
test "installed system and EFI recovery use the system state partition" {
  try ignore(installed_board(Direct, wan=None, lan=None)) catch {
    _ => ()
  } noraise {
    _ => fail("installed board must reject direct boot")
  }
  for transport in [@model.BootTransport::Efi, UBoot] {
    for slot in [@model.SystemSlot::A, B] {
      for trial in [false, true] {
        let context : @model.BootContext = Installed(transport, slot, trial)
        let board = installed_board(context, wan=None, lan=None)
        assert_eq(board.media.settings(), "/dev/vda2")
        assert_true(board.radio is Absent && board.lab_control is None)
        try
          ignore(installed_board(context, wan=Some("wan"), lan=Some("lan0")))
        catch {
          _ => ()
        } noraise {
          _ => fail("installed virt context accepted on BPI-R3")
        }
        try
          ignore(installed_board(context, wan=Some("eth1"), lan=Some("eth0")))
        catch {
          _ => ()
        } noraise {
          _ => fail("installed virt must reject inherited port overrides")
        }
      }
    }
  }
  let recovery = installed_board(EfiRecovery, wan=None, lan=None)
  assert_true(recovery.media is Efi && recovery.radio is Absent)
  try
    ignore(installed_board(EfiRecovery, wan=Some("eth1"), lan=Some("eth0")))
  catch {
    _ => ()
  } noraise {
    _ => fail("recovery must reject inherited port overrides")
  }
}

///|
test "installed virt port identity survives enumeration order and fails closed" {
  let wan = "52:54:00:00:01:01"
  let lan = "52:54:00:00:02:01"
  assert_eq(
    installed_virt_pair([("eth0", wan), ("eth1", lan)]),
    ("eth0", "eth1"),
  )
  assert_eq(
    installed_virt_pair([("eth0", lan), ("eth1", wan)]),
    ("eth1", "eth0"),
  )
  assert_eq(
    installed_virt_pair([("eth0", wan), ("eth2", lan)]),
    ("eth0", "eth2"),
  )
  for
    inventory in [
      [("eth0", wan)],
      [("eth0", wan), ("eth1", wan)],
      [("eth0", wan), ("eth3", lan)],
      [("wan", wan), ("eth1", lan)],
      [("eth0", wan), ("eth1", lan), ("eth2", lan)],
    ] {
    try ignore(installed_virt_pair(inventory)) catch {
      _ => ()
    } noraise {
      _ => fail("ambiguous or unsupported Ethernet inventory")
    }
  }
}

///|
test "recovery reuses matching state and data mounts and refuses conflicts" {
  let table =
    #|rootfs / rootfs rw 0 0
    #|/dev/vda1 /data ext4 rw,nodev,noexec,nosuid,noatime 0 0
    #|/dev/vda2 /state ext4 rw 0 0
  @linux.FileSystem::Ext4("/dev/vda2", restricted=false).ensure("/state", table)
  @linux.FileSystem::Ext4("/dev/vda1", restricted=true).ensure("/data", table)
  for
    row in [
      table, "/dev/vda /state tmpfs rw 0 0", "/dev/vda /state ext4 rw 0 0\n/dev/vda /state ext4 rw 0 0",
    ] {
    try
      @linux.FileSystem::Ext4("/dev/vda", restricted=false).ensure(
        "/state", row,
      )
    catch {
      _ => ()
    } noraise {
      _ => fail("unexpected mount allowed")
    }
  }
}

///|
fn alternative_settings() -> @model.Settings {
  {
    wan_mode: Static,
    wan: "198.51.100.131",
    wan_prefix: 26,
    gateway: "198.51.100.129",
    resolver: "203.0.113.53",
    lan: "172.22.9.1",
    lan_prefix: 23,
    first: "172.22.8.240",
    last: "172.22.8.249",
    reservations: [],
    allow_http: false,
  }
}

///|
test "a bridged station shares LAN policy, listeners and health checks" {
  let ports = lab_ports("eth1", "eth0", shared=true)
  assert_true(ports.wireless_subnet() is None)
  let rules = ports.rules(@model.Settings::initial())
  assert_false(rules.contains("wlan0"))
  assert_false(rules.contains("10.43.0."))
  assert_true(rules.contains("iifname \"eth0\" udp dport 67 accept"))
  assert_true(
    ports.dns_records().contains("--host-record=origin.test,192.0.2.1"),
  )
  assert_true(wireless_checks(None).resources is [(AccessPoint, _)])
}

///|
test "wired policy stays independent of radio and origin across settings changes" {
  let direct = wired_ports(Some("eth1"), Some("eth0"))
  let lab = lab_ports("eth1", "eth0")
  assert_true(direct.dns_records().is_empty())
  assert_true(lab.dns_records().contains("--host-record=origin.test,192.0.2.1"))
  let initial = @model.Settings::initial()
  let changed = alternative_settings()
  for s in [initial, changed, initial] {
    let subnet = if s == initial { "10.42.0.0/24" } else { "172.22.8.0/23" }
    assert_true(s.problem(wireless=lab.wireless_subnet()) is None)
    let wired = direct.rules(s)
    let simulated = lab.rules(s)
    assert_true(
      simulated.contains(
        "iifname \"wlan0\" ip daddr 10.43.0.1 udp dport 53 accept",
      ),
    )
    assert_true(simulated.contains("iifname \"wlan0\" udp dport 67 accept"))
    for rules in [wired, simulated] {
      assert_false(rules.contains("udp dport { 53, 67 }"))
      assert_true(rules.contains("iifname \"eth0\" udp dport 67 accept"))
      assert_true(
        rules.contains("iifname \"eth0\" ip daddr \{s.lan} udp dport 53 accept"),
      )
      assert_true(
        rules.contains(
          "iifname \"eth0\" ip daddr \{s.lan} tcp dport { 53, 443 } accept",
        ),
      )
      assert_true(
        rules.contains(
          "iifname \"eth0\" oifname \"eth1\" ip saddr \{subnet} accept",
        ),
      )
      assert_true(
        rules.contains("oifname \"eth1\" ip saddr \{subnet} masquerade"),
      )
      assert_eq(rules.contains("tcp dport 80 reject"), !s.allow_http)
    }
    for marker in ["wlan0", "10.43.", "192.0.2.1"] {
      assert_false(wired.contains(marker))
      assert_true(simulated.contains(marker))
    }
  }
}

///|
test "DNS uses the WAN resolver while DHCP advertises the LAN mask and router" {
  let direct = wired_ports(Some("eth1"), Some("eth0"))
  let lab = lab_ports("eth1", "eth0")
  assert_eq(direct.wireless_subnet(), None)
  assert_eq(lab.wireless_subnet(), Some(lab_wireless))
  let candidate = alternative_settings()
  for board in [direct, lab] {
    let args = board.lan_dns_args(candidate)
    let dhcp = board.lan_dns_args(candidate, role=Dhcp)
    for
      option in [
        "--interface=eth0", "--no-resolv", "--server=203.0.113.53@eth1", "--txt-record=ready.openlepus.test,wired",
      ] {
      assert_true(args.contains(option))
    }
    for
      option in [
        "--interface=eth0", "--dhcp-range=172.22.8.240,172.22.8.249,255.255.254.0,1h",
        "--dhcp-option=3,172.22.9.1", "--dhcp-option=6,172.22.9.1",
      ] {
      assert_true(dhcp.contains(option))
    }
    assert_eq(
      args.contains("--host-record=origin.test,192.0.2.1"),
      board.fixture is Some(_),
    )
    assert_false(dhcp.contains("--dhcp-option=6,203.0.113.53"))
  }
}

///|
test "ordinary images never admit LAN time requests" {
  let direct = wired_ports(Some("eth1"), Some("eth0"))
  let s = @model.Settings::initial()
  let closed = direct.rules(s)
  assert_false(closed.contains("udp dport 123"))
}

///|
async test "TF console filters link chatter without raising a quieter log level" {
  let root = @fs.tmpdir(prefix="openlepus-console")
  defer @fs.remove(root, recursive=true)
  let path = root + "/printk"
  for level in [4, 6, 7, 10] {
    let current = "\{level}\t4\t1\t7\n"
    @fs.write_text(path, current)
    limit_tf_console(path)
    assert_eq(@fs.read_text(path), if level > 6 { "6\n" } else { current })
  }
}

///|
test "router discovery is opt-in and restricted to the current wired subnet" {
  let wired = wired_ports(Some("wan"), Some("lan0"))
  let initial = @model.Settings::initial()
  assert_false(wired.rules(initial, mdns=false).contains("5353"))
  let first = wired.rules(initial, mdns=true)
  let bridged = wired_ports(Some("wan"), Some("br-lan"))
  assert_eq(
    bridged.rules(initial, mdns=true),
    first.replace_all(old="lan0", new="br-lan"),
  )
  assert_true(
    first.contains(
      "iifname \"lan0\" ip saddr 10.42.0.0/24 ip daddr { 224.0.0.251, 10.42.0.1 } udp dport 5353 accept",
    ),
  )
  assert_true(first.contains("ip daddr 10.42.0.1 udp dport 53 accept"))
  let changed = wired.rules(alternative_settings(), mdns=true)
  assert_true(
    changed.contains("ip saddr 172.22.8.0/23 ip daddr { 224.0.0.251,"),
  )
  assert_false(changed.contains("10.42.0.1"))
  assert_false(
    lab_ports("eth1", "eth0").rules(initial, mdns=true).contains("5353"),
  )
}

///|
test "only the matching consumed trial can confirm" {
  let hash = Bytes::make(32, 1)
  let id = @hex.encode(hash)
  let tail = hash + Bytes::make(472, 0)
  let receipt = b"OLR3SD01" + tail
  let trial = b"OLR3TRIE" + tail
  let good = b"OLR3GOOD" + tail
  assert_eq(confirmation(receipt + trial, id), Some(good))
  for
    bad in [
      receipt,
      receipt + good,
      receipt + b"OLR3PEND" + tail,
      Bytes::make(512, 0) + trial,
      receipt + trial + b"x",
    ] {
    assert_eq(confirmation(bad, id), None)
  }
  assert_eq(confirmation(receipt + trial, "wrong"), None)
}

///|
test "Compact trials can confirm only the mounted root's own selection" {
  let (a, original) = trial_location("abc")
  let (b, digest) = trial_location("b-abc")
  assert_eq(original, digest)
  assert_eq(trial_offset(a, "229376", "32768", true), Some(0L))
  assert_eq(trial_offset(b, "294912", "32768", true), Some(1024L))
  assert_eq(trial_offset(a, "294912", "32768", true), None)
  assert_eq(trial_offset(b, "229376", "32768", true), None)
  assert_eq(trial_offset(b, "294912", "32767", true), None)
  assert_eq(trial_offset(b, "294912", "32768", false), None)
}

///|
test "Factory confirmation binds generation, slot and payload to the attempted boot" {
  let header = b"OLUP\x01\x00\x00\x00\x00\x02\x00\x00" + Bytes::make(500, 1)
  let slot : @rescue.CompactSlot = B
  let receipt = slot.receipt(2, header, Bytes::make(32, 2))
  let digest = @sha2.hash(receipt, kind=Sha256)
  let id = @hex.encode(digest)
  let tail = digest + Bytes::make(472, 0)
  let trial = b"OLR3TRIE" + tail
  assert_eq(confirmation(receipt + trial, id, slot~), Some(b"OLR3GOOD" + tail))
  assert_eq(confirmation(receipt + trial, id, slot=A), None)
  assert_eq(confirmation(receipt + trial, "stale", slot~), None)
  assert_eq(confirmation(receipt + b"OLR3PEND" + tail, id, slot~), None)
  assert_eq(
    confirmation(slot.receipt(4, header, Bytes::make(32, 2)) + trial, id, slot~),
    None,
  )
}
