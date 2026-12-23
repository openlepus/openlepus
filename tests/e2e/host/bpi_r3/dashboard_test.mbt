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
      @lab.production(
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
