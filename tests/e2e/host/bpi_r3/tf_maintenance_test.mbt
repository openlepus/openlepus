///|
async fn template(maintenance : Bool, input? : Bytes) -> Unit {
  let name = if maintenance {
    "device-tf-local-native-shell"
  } else {
    "device-tf-local"
  }
  let names = @fs.readdir(@lab.artifact(name))
  names.sort()
  assert_eq(names, ["boot.cpio", "root.sqfs"])
  let a = @shared.open_archive(
    match input {
      Some(data) => data
      None => @lab.load(name + "/boot.cpio")
    },
  )
  assert_eq(@shared.audit(a), [])
  let files = @shared.new_system()
  fn add(path : String, mode : Int32, data : Bytes) -> Unit {
    @shared.expect_file(files, path, mode, data)
  }
  for
    dir in [
      "bin", "dev", "etc", "lib", "run", "sbin", "usr", "usr/bin", "usr/lib", "usr/sbin",
      "usr/share", "usr/share/licenses", "usr/share/licenses/moonnetlink", "var",
      "www",
    ] {
    add("/" + dir, 0o040755, b"")
  }
  for dir in ["/sys", "/proc"] {
    add(dir, 0o040555, b"")
  }
  for dir in ["/state", "/run/wifi"] {
    add(dir, 0o040700, b"")
  }
  add("/tmp", 0o041777, b"")
  add("/etc/tf-local", 0o040500, b"")
  add("/etc/release", 0o100444, @utf8.encode(@shared.tf_label(a) + "\n"))
  add("/dev/console", 0o020600, b"")
  add("/var/run", 0o120777, b"/run\x00")
  for ext in ["crt", "key"] {
    add(
      "/etc/admin." + ext,
      0o120777,
      @utf8.encode("/run/device/server." + ext + "\u0000"),
    )
  }
  for marker in ["lepus-layout", "tf-operations"] {
    add("/etc/" + marker, 0o100444, b"board\n")
  }
  add(
    "/etc/group",
    0o100644,
    @fs.read_binary(@lab.root + "/platform/linux/lab.group"),
  )
  let mut passwd = @fs.read_text(@lab.root + "/platform/linux/lab.passwd")
  if maintenance {
    add("/etc/securetty", 0o100644, b"ttyS0\n")
    add("/etc/lepus-native-shell", 0o100444, b"1\n")
    let root = "root:x:0:0:root:/:/bin/false"
    assert_true(passwd.contains(root))
    passwd = passwd.replace_all(old=root, new="root:x:0:0:root:/:/bin/lsh")
  }
  add("/etc/passwd", 0o100644, @utf8.encode(passwd))
  for
    file in [
      "bridge.js", "transfer.js", "gateway.webp", "mark.webp", "icons.svg",
    ] {
    add(
      "/www/" + file,
      0o100644,
      @fs.read_binary(@lab.root + "/apps/dashboard/public/" + file),
    )
  }
  for file in ["style.css", "tf-en.html", "tf-zh-CN.html"] {
    add("/www/" + file, 0o100644, @lab.load("pages/" + file))
  }
  add(
    "/www/web.wasm",
    0o100644,
    @lab.load("wasm-gc/release/build/openlepus/dashboard/dashboard.wasm"),
  )
  @lab.check_catalog(
    a,
    if maintenance {
      "maintenance"
    } else {
      "production"
    },
    "board-init",
    false,
    template=files,
  )
}

///|
async fn raw_tf(path : String, name : String) -> Unit {
  let size = 240L * 1048576L
  ignore(gpt(path, size))
  let boot = "bpi-r3/kernel/out/arch/arm64/boot/"
  let dtb = @lab.load(boot + "dts/mediatek/mt7986a-bananapi-bpi-r3-sd.dtb")
  assert_true(dtb.find(b"mac-address\x00") is None)
  let root = @lab.load(name + "/root.sqfs")
  let length = be(region(path, 64 * mib, 8), 4)
  guard length > 0 && length <= 8 * mib else { fail("invalid FIT size") }
  let fit = region(path, 64 * mib, length)
  assert_true(fit.find(dtb) is Some(_))
  let loads = [(64 * mib, fit, "0x58000000"), (112 * mib, root, "0x50000000")]
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let zero = Bytes::make(mib, 0)
  let mut cursor = 17408L
  async fn gap(end : Int64) {
    assert_true(cursor <= end)
    while cursor < end {
      let n = if end - cursor > 1048576L {
        mib
      } else {
        (end - cursor).to_int()
      }
      assert_true(
        file.at(cursor).read_exactly(n)[:] == zero[:n],
        msg="nonzero TF gap at \{cursor}",
      )
      cursor += n.to_int64()
    }
  }
  async fn verify(offset : Int32, expected : Bytes) {
    gap(offset.to_int64())
    assert_true(
      file.at(cursor).read_exactly(expected.length()) == expected,
      msg="unexpected payload at " + offset.to_string(),
    )
    cursor += expected.length().to_int64()
  }
  let bl2 = region(path, 17408, 0x32194)
  assert_eq(
    digest(bl2),
    "7895512474b3e5fbfea02534ea8072c91f74d982609214eafb5ad7ab22ee87ff",
  )
  cursor += bl2.length().to_int64()
  let cmds = ["mmc dev 0 0"]
  for (pos, data, addr) in loads {
    cmds.push(
      "mmc read " +
      addr +
      " 0x" +
      (pos / 512).to_string(radix=16) +
      " 0x" +
      ((data.length() + 511) / 512).to_string(radix=16),
    )
  }
  cmds.append([
    "hash sha256 0x50000000 0x" +
    root.length().to_string(radix=16) +
    " rootdigest",
    "test \"${rootdigest}\" = " + digest(root),
    "setenv bootargs console=ttyS0,115200 root=/dev/mmcblk0p9 rootwait rootfstype=squashfs ro init=/init OPENLEPUS_ROLE=router OPENLEPUS_WAN=wan OPENLEPUS_LAN=lan0",
    "bootm 0x58000000",
  ])
  let text = @utf8.encode(
    [
      "bootcmd=" + cmds.join(" && "),
      "bootdelay=0",
      "bootmenu_delay=0",
      "bootmenu_0=OpenLepus=run bootcmd",
      "bootmenu_default=0",
    ].join("\u0000"),
  )
  let payload = @lab.join_bytes([
    text,
    Bytes::make(0x40000 - 5 - text.length(), 0),
  ])
  for i in 0..<2 {
    let buf = @buffer.Buffer()
    buf.write_uint_le(@crc32.checksum(payload))
    buf.write_byte((i + 1).to_byte())
    buf.write_bytesview(payload)
    verify(4 * mib + i * 0x40000, buf.to_bytes())
  }
  let fip = region(path, 0x680000, 0x11f6c4)
  assert_eq(
    digest(fip),
    "2e029203fa5e7a593758879fe97a759e8cd6e9caa6e58743a603682d63d19692",
  )
  verify(0x680000, fip)
  verify(64 * mib, fit)
  gap(80L * 1048576L)
  cursor = 112L * 1048576L
  verify(112 * mib, root)
  gap(size - 33L * 512L)
}

///|
async test "local TF maintenance keeps a fresh identity and separate native console" {
  template(true)
  card("tf-local-native-shell", dir => {
    let path = dir + "/sd.img"
    fresh_state(dir, path)
    raw_tf(path, "device-tf-local-native-shell")
    let mut id = ""
    boot(
      dir,
      b => {
        b.enter()
        assert_true(
          b.command("status", "Memory total: ").contains("Executable: /bin/lsh"),
        )
        b.send("exit")
        ignore(b.child_pid("init: serial rescue pid="))
        b.enter()
        ignore(b.command("service status", "Controller observation: current"))
        id = b.log.identity
        b.check_wired(id)
      },
      web=true,
    )
    boot(
      dir,
      b => {
        assert_true(id == b.log.identity)
        b.check_wired(id)
      },
      web=true,
    )
  })
}
