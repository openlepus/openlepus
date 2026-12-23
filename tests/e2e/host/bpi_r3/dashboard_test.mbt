///|
async fn production(
  dir : String,
  identity : String,
  program : String,
  tf~ : Bool = false,
) -> Unit {
  let data = @lab.load(identity + "/boot.cpio")
  let entries = hardware_layout(data)
  let archive = @shared.open_archive(data)
  assert_eq(entries.contains("etc/tf-operations"), tf)
  assert_eq(entries.contains("etc/tf-local"), tf)
  let page = if tf { "tf" } else { "router" }
  let pages = entries.filter(n => n.has_prefix("www/") && n.has_suffix(".html"))
  pages.sort()
  assert_eq(pages, ["www/" + page + "-en.html", "www/" + page + "-zh-CN.html"])
  if tf {
    template(false)
  } else {
    @lab.check_catalog(archive, "production", program, false)
  }
  assert_eq(@shared.audit(archive), [])
  for name in entries {
    assert_false(
      [
        "dnsmasq", "lab", "observer", "hostapd", "nginx", "admin.conf", "https-trace",
      ].any(s => name == s || name.has_suffix("/" + s)),
    )
  }
  assert_false(entries.contains("bin/lsh"))
  let links = [
    "sbin/lepus", "sbin/network", "sbin/manager", "sbin/httpd", "sbin/dhcpd", "sbin/dnsd",
    "sbin/ntpd",
  ]
  ignore(
    run(
      "cpio",
      [
        "-id",
        "--quiet",
        "-F",
        @lab.artifact(identity + "/boot.cpio"),
        ..links,
        "init",
        "sbin/init",
        "etc/lepus-layout",
      ],
      cwd=dir,
    ),
  )
  async fn inode(file : String) {
    run("stat", ["-c", "%d:%i", dir + "/" + file])
  }
  for name in links {
    assert_true(inode(name) == inode("sbin/lepus"))
  }
  assert_true(inode("init") == inode("sbin/init"))
  assert_true(
    @fs.read_binary(dir + "/sbin/lepus") == @lab.load("aarch64/lepus"),
  )
  assert_true(@fs.read_binary(dir + "/init") == @lab.load("aarch64/" + program))
  assert_true(@fs.read_binary(dir + "/etc/lepus-layout") == b"board\n")
  assert_eq(data.find(b"watchdog lab:") is Some(_), program == "watchdog-init")
}

///|
async fn Board::dashboard(
  self : Board,
  identity : String,
  scenario~ : String = "bpi-r3",
  extra~ : Map[String, String] = Map([]),
) -> Unit {
  let cert = @lab.artifact(identity + "/server.crt")
  let pin = @lab.check_https(self.dir, self.port, cert, true)
  ignore(
    run("moon", [
      "-C", "tests/e2e/browser", "build", "routing/probe", "--deny-warn",
    ]),
  )
  extra["OPENLEPUS_PIN"] = pin
  @lab.run_browser(
    self.group,
    [
      "run",
      "routing",
      "--target",
      "js",
      "--deny-warn",
      "--",
      scenario,
      self.port,
      "120000",
    ],
    extra,
    (path, body) => {
      guard path == "/routing" && body == "https" else {
        fail("unexpected browser command")
      }
      @lab.check_https(self.dir, self.port, cert, false)
    },
  )
}

///|
async test "BPI-R3 boots from microSD and serves the wired dashboard with WAN unplugged" {
  let target = @env.get_env_var("OPENLEPUS_BPI_R3_TARGET").unwrap_or("")
  guard target is ("" | "hardware" | "rescue" | "uboot-rescue") else {
    fail("expected a provisioned board image")
  }
  let hardware = target == "hardware"
  let identity = if hardware { "device-hardware" } else { "device" }
  card(
    target,
    dir => {
      production(
        dir,
        identity,
        if hardware {
          "board-init"
        } else {
          "device-init"
        },
      )
      let data = @lab.load(identity + "/boot.cpio")
      ignore(@lab.identity(identity, data, []))
      assert_true(data.find(b"sbin/serial-rescue\x00") is None)
      boot(dir, b => b.dashboard(identity), web=true)
    },
    deadline=240000,
  )
}

///|
async test "BPI-R3 hardware GPT relocation preserves all eight partitions on a larger card" {
  if @env.get_env_var("OPENLEPUS_BPI_R3_TARGET") != Some("hardware") {
    println("GPT relocation requires hardware profile")
    return
  }
  card("hardware", dir => {
    let path = dir + "/sd.img"
    let entries = gpt(path, 4294967296L)
    ignore(run("truncate", ["-s", "8G", path]))
    ignore(run("sgdisk", ["--move-second-header", path]))
    assert_true(gpt(path, 8589934592L) == entries)
    ignore(
      run("cmp", [
        "-i",
        "17408",
        "-n",
        ((1114112 - 34) * 512).to_string(),
        @lab.artifact("bpi-r3/hardware-disk/sd.img"),
        path,
      ]),
    )
  })
}
