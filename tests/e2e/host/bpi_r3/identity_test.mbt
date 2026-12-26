///|
async fn cold(dir : String) -> (String, Bytes) {
  let mut id = ""
  boot(
    dir,
    b => {
      id = b.log.identity
      b.check_wired(id)
    },
    web=true,
  )
  (id, run("openssl", ["x509", "-in", dir + "/wired.pem"]))
}

///|
async test "fresh TF cards initialize independently and retain their offline HTTPS identity" {
  card(
    "tf-local",
    dir => {
      let first = cold(dir)
      let second = cold(dir)
      assert_true(first == second)
      let other_dir = dir + "/other-card"
      @fs.mkdir(other_dir)
      ignore(
        run("cp", [
          "--sparse=always",
          "--reflink=auto",
          @lab.artifact("bpi-r3/tf-local-disk/sd.img"),
          other_dir + "/sd.img",
        ]),
      )
      let other = cold(other_dir)
      let a = first.0.trim().split(" ").to_array()
      let b = other.0.trim().split(" ").to_array()
      assert_true(a[2] != b[2] && a[5] != b[5])
      async fn key(folder : String) {
        run("openssl", [
          "x509",
          "-in",
          folder + "/wired.pem",
          "-pubkey",
          "-noout",
        ])
      }
      assert_true(key(dir) != key(other_dir))
      async fn record(name : String, identity : String, cert : Bytes) {
        let env = "Loading Environment from MMC... Reading from MMC(0)... OK"
        let lines = [
          "F0: 102B 0000", "F5: 0000 0000", "NOTICE: BL2: v2.13.0 (mt7986-sdmmc-ddr4)",
          "NOTICE: WDT: Cold boot", "U-Boot 2025.10", env, env,
        ]
        for block in [131072, 229376] {
          lines.push(
            "MMC read: dev # 0, block # \{block}, count 46 ... 46 blocks read: OK",
          )
        }
        for part in ["kernel", "fdt"] {
          lines.push(
            "## Loading " + part + " (any) from FIT Image at 58000000 ...",
          )
          lines.push("Verifying Hash Integrity ... sha256+ OK")
        }
        lines.append([
          "Starting kernel ...",
          "init: ready pid=1",
          identity.trim().to_owned(),
          "BPI-R3 microSD state and switch ports ready",
          "https ready",
          "routing ready wan=wan lan=lan0",
          "private sample " + name,
        ])
        @fs.write_text(dir + "/" + name, lines.join("\r\n"))
        @fs.write_binary(dir + "/" + name + ".pem", cert)
      }
      record("first", first.0, first.1)
      record("second", second.0, second.1)
      record("other", other.0, other.1)
      record(
        "wrong-id",
        second.0.replace_all(old=a[2].to_owned(), new=b[2].to_owned()),
        second.1,
      )
      async fn check(name : String, cert : String, ok : Bool) {
        let result = @async.with_timeout(20000, () => {
          @process.run(
            "moon",
            [
              "run",
              "tools/e2e.mbtx",
              "--",
              "bpi-r3-wired",
              "fit",
              dir + "/first",
              dir + "/first.pem",
              dir + "/" + name,
              dir + "/" + cert + ".pem",
            ],
            cwd=@lab.root,
            stdout=Collect,
            stderr=Collect,
          )
        })
        let text = result.stdout_text() + result.stderr_text()
        for
          value in [
            dir,
            a[2].to_owned(),
            b[2].to_owned(),
            a[5].to_owned(),
            b[5].to_owned(),
            "private sample",
            "BEGIN CERTIFICATE",
          ] {
          assert_false(text.contains(value))
        }
        assert_eq(result.exit_code, if ok { 0 } else { 1 })
      }
      check("second", "second", true)
      for n in ["first", "other", "wrong-id"] {
        check(n, n, false)
      }
      check("second", "other", false)
      for
        invalid in [Bytes::make(16385, 0), @lab.join_bytes([second.1, first.1])] {
        @fs.write_binary(dir + "/second.pem", invalid)
        check("second", "second", false)
      }
    },
    deadline=300000,
  )
}

///|
async test "TF reset requires committed intent and resumes partial cleanup" {
  card(
    "tf-local",
    dir => {
      let disk = dir + "/sd.img"
      let file = dir + "/state.ext4"
      async fn extract() {
        @fs.write_binary(file, region(disk, 80 * mib, 32 * mib))
      }
      async fn debug(cmd : String) -> String {
        @process.run(
          "debugfs",
          ["-w", "-R", cmd, file],
          cwd=dir,
          stdout=Collect,
          stderr=Collect,
          accepted_exit_code=c => c == 0,
        ).stdout_text()
      }
      async fn has(name : String) -> Bool {
        debug("ls -p /").contains("/" + name + "/")
      }
      async fn seed(name : String) {
        assert_false(has(name))
        ignore(debug("write sample /" + name))
        assert_true(debug("cat /" + name) == "yes")
      }
      async fn recover() {
        extract()
        ignore(inspect("e2fsck", ["-E", "journal_only", "-y", file]))
      }
      extract()
      @fs.write_text(dir + "/sample", "yes")
      for
        name in [
          "identity.tmp", "reset.tmp", "dhcp-radio.v1.initialized", "dhcp-radio.v1.keep",
        ] {
        seed(name)
      }
      patch(disk, 80 * mib, @fs.read_binary(file))
      let first = cold(dir)
      recover()
      assert_false(has("identity.tmp"))
      assert_true(has("dhcp-radio.v1.initialized"))
      if has("reset.tmp") {
        ignore(debug("rm /reset.tmp"))
      }
      assert_false(has("reset.tmp"))
      seed("reset")
      assert_false(has("settings"))
      seed("dhcp-radio.v1.tmp")
      seed("dhcp-radio.v1")
      patch(disk, 80 * mib, @fs.read_binary(file))
      assert_true(cold(dir) == first)
      recover()
      for
        name in [
          "reset", "dhcp-radio.v1", "dhcp-radio.v1.tmp", "dhcp-radio.v1.initialized",
        ] {
        assert_false(has(name))
      }
      assert_true(debug("cat /dhcp-radio.v1.keep") == "yes")
    },
    deadline=240000,
  )
}

///|
async fn rejected(action : async () -> Unit, reason : String) -> Unit {
  action() catch {
    err => {
      assert_true(
        err.to_string().contains(reason),
        msg="expected " + reason + " got " + err.to_string(),
      )
      return
    }
  }
  fail("accepted malformed TF image")
}

///|
async test "unbooted TF template contains production programs and fresh state" {
  let dir = @fs.tmpdir(prefix="tf-template-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  template(false)
  @lab.production(dir, "device-tf-local", "board-init", tf=true)
  let disk = @lab.artifact("bpi-r3/tf-local-disk/sd.img")
  assert_true(@fs.kind(disk, follow_symlink=false) is Regular)
  fresh_state(dir, disk)
  raw_tf(disk, "device-tf-local")
}

///|
async test "unbooted TF rejects deferred inode table initialization" {
  let dir = @fs.tmpdir(prefix="tf-itable-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  let file = dir + "/lazy.ext4"
  ignore(
    inspect("mkfs.ext4", [
      "-q", "-E", "nodiscard,lazy_itable_init=1", file, "32M",
    ]),
  )
  rejected(() => check_ext4(file), "deferred inode initialization")
}

///|
async test "unbooted TF rejects hidden data outside the application archive" {
  card("tf-local", dir => {
    let disk = dir + "/sd.img"
    let file = dir + "/state.ext4"
    @fs.write_binary(file, region(disk, 80 * mib, 32 * mib))
    async fn number(command : String, prefix : String) -> Int32 {
      for line in inspect("debugfs", ["-R", command, file]).split("\n") {
        if line.strip_prefix(prefix) is Some(rest) {
          return @string.parse_int(rest.trim())
        }
      }
      fail("missing filesystem field")
    }
    let free = number("ffb", "Free blocks found:")
    let size = number("stats", "Block size:")
    assert_true(free > 0 && size >= 1024 && (free + 1) * size <= 32 * mib)
    patch(file, free * size, b"\xa5")
    rejected(() => check_ext4(file), "nonzero free block")
    patch(disk, 12 * mib, b"\xa5")
    rejected(() => raw_tf(disk, "device-tf-local"), "nonzero TF gap")
    let pos = 4 * mib + 0x40000
    patch(disk, pos + 8192, b"\xa5")
    rejected(
      () => raw_tf(disk, "device-tf-local"),
      "unexpected payload at " + pos.to_string(),
    )
  })
}

///|
async test "unbooted TF inventory rejects undeclared data and substituted resources" {
  let raw = @lab.load("device-tf-local/boot.cpio")
  template(false, input=raw)
  fn offset(name : String) -> (Int32, Int32) raise {
    let mut i = 0
    while i + 110 < raw.length() {
      fn field(k : Int32) -> Int32 raise {
        let start = i + 6 + k * 8
        @string.parse_int(@utf8.decode(raw[start:start + 8]), radix=16)
      }
      let n = field(11)
      let data = (i + 110 + n + 3) & -4
      if @utf8.decode(raw[i + 110:i + 110 + n - 1]) == name {
        return (i, data)
      }
      i = (data + field(6) + 3) & -4
    }
    fail("missing fixture entry " + name)
  }
  async fn alter(at : Int32, value : Bytes, reason : String) {
    let changed = @lab.join_bytes([
      raw[:at].to_owned(),
      value,
      raw[at + value.length():].to_owned(),
    ])
    rejected(() => template(false, input=changed), reason)
  }
  let bad = "unexpected TF entry"
  alter(offset("etc/group").0 + 110, b"etc/other", bad)
  alter(offset("etc/admin.key").1, b"/state/data/server.key\x00", bad)
  alter(offset("etc/tf-local").0 + 14, b"000041ed", bad)
  alter(offset("dev/console").0 + 86, b"00000002", "wrong TF console")
  alter(offset("sbin/lepus").0 + 22, b"000003e8", "ownership")
  alter(
    offset("www/tf-en.html").1,
    @lab.load("pages/tf-zh-CN.html")[:128].to_owned(),
    bad,
  )
  alter(
    offset("www/web.wasm").1 + 128,
    b"-----BEGIN PRIVATE KEY-----",
    "private material",
  )
}
