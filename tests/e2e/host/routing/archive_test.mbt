///|
fn artifact(name : String) -> String {
  @shared.build_path(
    @lab.root,
    @env.get_env_var("OPENLEPUS_BUILD_DIR").unwrap_or(""),
    name,
  )
}

///|
async fn load(path : String) -> Bytes {
  @fs.read_binary(artifact(path))
}

///|
async fn archive(name : String) -> (Bytes, Array[String]) {
  let input = load(name + ".cpio")
  let files = @shared.open_archive(input).paths()
  println("\{name} \{input.length()} bytes, \{files.length()} paths")
  (input, files)
}

///|
async fn identity(
  name : String,
  device : Bytes,
  others : Array[Bytes],
) -> String {
  let html = @fs.read_text(artifact(name + "/setup.html"))
  fn field(id : String) -> String raise {
    guard html.split("id=\"" + id + "\"").to_array() is [_, rest] &&
      rest.find(">") is Some(i) &&
      rest[i + 1:].find("<") is Some(n) &&
      n > 0 else {
      fail("missing setup field " + id)
    }
    rest[i + 1:i + 1 + n].to_owned()
  }
  for key in ["username", "password"] {
    assert_false(html.contains("id=\"" + key + "\""))
  }
  ignore(field("lan"))
  ignore(field("loopback"))
  let cert = @process.run(
    "openssl",
    [
      "x509",
      "-in",
      artifact(name + "/server.crt"),
      "-noout",
      "-subject",
      "-nameopt",
      "RFC2253",
      "-fingerprint",
      "-sha256",
    ],
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  )
  let fingerprint = field("fingerprint")
  guard cert.stdout_text().trim().split("\n").to_array() is [subject, hash] &&
    subject.to_owned() == "subject=CN=" + field("device") &&
    hash.has_suffix("=" + fingerprint) else {
    fail("certificate does not match setup card")
  }
  assert_true(device.find(b"etc/admin.users\x00") is None)
  for file in ["server.crt", "server.key"] {
    let contents = load(name + "/" + file)
    assert_true(device.find(contents) is Some(_), msg="missing device " + file)
    assert_true(
      others.every(other => other.find(contents) is None),
      msg="shared " + file,
    )
  }
  for image in [device, ..others] {
    assert_true(image.find(@utf8.encode(fingerprint)) is None)
  }
  fingerprint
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
  assert_true(candidate.find(load("aarch64/lepus-dhcpd")) is Some(_))
  let (keys, names) = archive("wired/identity")
  names.sort()
  assert_eq(names, ["etc/admin.crt", "etc/admin.key"])
  let peer = load("lab.cpio")
  let a = identity("admin", lab, [peer, wired, keys])
  let b = identity("wired", keys, [peer, wired, lab])
  assert_true(a != b)
  let boot = load("wired/boot.cpio")
  assert_eq(boot.length(), wired.length() + keys.length())
  assert_true(
    boot[:wired.length()] == wired[:] && boot[wired.length():] == keys[:],
  )
  for name in ["init", "router", "bin/busybox", "usr/sbin/dnsmasq", "sbin/nft"] {
    assert_true(files.contains(name) && fixture.contains(name), msg=name)
  }
  for name in ["usr/sbin/nginx", "etc/admin.conf", "run/https-trace"] {
    assert_false(files.contains(name) || fixture.contains(name), msg=name)
  }
  assert_true(files.contains("network") && !fixture.contains("network"))
  for
    name in [
      "lab", "run/wifi/initial", "sbin/ip", "usr/sbin/iw", "usr/sbin/hostapd", "usr/bin/hostapd_cli",
      "sbin/wpa_supplicant", "sbin/wpa_cli", ..names,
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
          "stop-lan-dhcp", "stop-radio-dhcp", "owner: pids lan-dhcp=", "owner: lan-pss-kib ",
          "52:54:00:00:01:01", "origin.test", "transfer.example.com", "wlan1", "relay ready",
          "wpa_supplicant", "/run/wifi/ap.conf",
        ],
      ),
    ] {
    let device = load("aarch64/" + dev)
    let development = load("aarch64/" + sample)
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
  }
}
