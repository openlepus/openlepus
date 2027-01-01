///|
async fn archive(name : String) -> (Bytes, Array[String]) {
  let input = @lab.load(name + ".cpio")
  let files = @shared.open_archive(input).paths()
  println("\{name} \{input.length()} bytes, \{files.length()} paths")
  (input, files)
}

///|
fn contains_marker(data : Bytes, marker : String) -> Bool {
  let wide = @buffer.Buffer()
  wide.write_string_utf16le(marker)
  data.find(@utf8.encode(marker)) is Some(_) ||
  data.find(wide.to_bytes()) is Some(_)
}

///|
async test "wired device archive excludes peer programs, radio tools and test identities" {
  let (lab, fixture) = archive("admin/router")
  let (wired, files) = archive("wired/router")
  let (candidate, workers) = archive("dhcp")
  assert_eq(workers, ["usr/sbin/lepus-dhcpd"])
  assert_false(files.contains(workers[0]) || fixture.contains(workers[0]))
  assert_true(candidate.find(@lab.load("aarch64/lepus-dhcpd")) is Some(_))
  let (keys, names) = archive("wired/identity")
  names.sort()
  assert_eq(names, ["etc/admin.crt", "etc/admin.key"])
  let peer = @lab.load("lab.cpio")
  let peer_files = @shared.open_archive(peer).paths()
  for name in ["bin/busybox", "usr/sbin/dnsmasq"] {
    assert_false(peer_files.contains(name), msg=name)
  }
  let a = @lab.identity("admin", lab, [peer, wired, keys])
  let b = @lab.identity("wired", keys, [peer, wired, lab])
  assert_true(a != b)
  for name in ["etc/admin.crt", "etc/admin.key"] {
    let data = @process.run(
      "unsquashfs",
      ["-cat", @lab.artifact("wired/root.sqfs"), name],
      stdout=Collect,
      accepted_exit_code=c => c == 0,
    ).stdout_binary()
    assert_true(!data.is_empty() && keys.find(data) is Some(_))
  }
  assert_false(
    files.contains("usr/sbin/dnsmasq") || fixture.contains("usr/sbin/dnsmasq"),
  )
  let profiles = ["native"]
  if @lab.profile() != "native" {
    let (_, reference) = archive("lab/reference")
    assert_eq(reference, ["usr/sbin/dnsmasq"])
    profiles.append(["combined", "dhcp"])
  }
  let dir = @fs.tmpdir(prefix="openlepus-layers-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  for services in profiles {
    let root = @lab.wired_image(dir, services~)
    let paths = @process.run("unsquashfs", ["-ls", root], stdout=Collect, accepted_exit_code=c => {
      c == 0
    }).stdout_text()
    assert_false(paths.contains("/sbin/nft"))
    assert_eq(paths.contains("/usr/sbin/dnsmasq"), services != "native")
    assert_eq(paths.contains("/usr/sbin/lepus-dhcpd"), services != "combined")
    assert_eq(paths.contains("/usr/sbin/lepus-dnsd"), services == "native")
  }
  for name in ["init", "router", "sbin/ip"] {
    assert_true(files.contains(name) && fixture.contains(name), msg=name)
  }
  for
    name in [
      "sbin/nft", "usr/lib/libnftables.so.1", "bin/busybox", "usr/sbin/nginx", "etc/admin.conf",
      "etc/https-trace", "usr/sbin/iw", "usr/bin/hostapd_cli", "sbin/wpa_cli",
    ] {
    assert_false(files.contains(name) || fixture.contains(name), msg=name)
  }
  assert_true(files.contains("network") && !fixture.contains("network"))
  for
    name in [
      "lab", "etc/wifi-initial", "usr/sbin/hostapd", "sbin/wpa_supplicant", ..names,
    ] {
    assert_true(fixture.contains(name) && !files.contains(name), msg=name)
  }
  let common = [
    "OPENLEPUS_STATION", "/run/store-fault", "/run/owner-action", "/run/radio-fault",
    "OPENLEPUS_UPLINK", "/run/peer-action",
  ]
  for
    (dev, sample, markers) in [
      (
        "wired-fixture-init",
        "init",
        ["init: commands status restart reboot poweroff"],
      ),
      (
        "network",
        "lab",
        [
          "OPENLEPUS_TRIAL", "OPENLEPUS_FORWARDING", "OPENLEPUS_LAN_BRIDGE", "dhcp-status",
          "stop-lan-dhcp", "stop-radio-dhcp", "dns-status", "/smaps_rollup", "52:54:00:00:01:01",
          "origin.test", "transfer.example.com", "wlan1", "relay ready", "wpa_supplicant",
          "/run/wifi/ap.conf",
        ],
      ),
    ] {
    let device = @lab.load("aarch64/" + dev)
    let development = @lab.load("aarch64/" + sample)
    assert_true(
      wired.find(device) is Some(_) && lab.find(development) is Some(_),
    )
    for marker in [..common, ..markers] {
      assert_true(
        contains_marker(development, marker),
        msg="missing control marker " + marker,
      )
      assert_false(
        contains_marker(device, marker),
        msg="unexpected fixture " + marker,
      )
    }
    // Clang can split interpolated log prefixes across instructions. The lab
    // console checks both complete replies when it runs dhcp-status.
    if dev == "network" {
      for prefix in ["owner: pids lan-dhcp=", "owner: lan-pss-kib "] {
        assert_false(
          contains_marker(device, prefix),
          msg="unexpected fixture " + prefix,
        )
      }
    }
  }
}
