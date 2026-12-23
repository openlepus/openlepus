///|
let mib = 1048576

///|
let block = 131072

///|
let slot_a : Int32 = 49 * mib

///|
let slot_b : Int32 = 97 * mib

///|
let gate : @async.Mutex = @async.Mutex()

///|
fn env(key : String) -> String {
  @env.get_env_var("OPENLEPUS_" + key).unwrap_or("")
}

///|
let direct : Bool = env("DIRECT_EFI") != ""

///|
let install : Bool = direct && env("BROWSER_INSTALL") != ""

///|
let reference : Bool = env("LAB_REFERENCE") == "1"

///|
let upgrade : Bool = env("INSTALLED_UPGRADE") == "1"

///|
let production : Bool = !reference && !upgrade

///|
let recovery : Bool = !install && env("RECOVERY") != ""

///|
let images : String = (if direct { "direct" } else { "efi" }) +
  (if reference { "-lab-reference" } else { "" })

///|
fn image(name : String) -> String {
  @lab.artifact(images + "/" + name)
}

///|
async fn region(path : String, offset : Int32, n : Int32) -> Bytes {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  file.at(offset.to_int64()).read_exactly(n)
}

///|
async fn patch(path : String, offset : Int32, data : BytesView) -> Unit {
  let file = @fs.open(path, mode=WriteOnly, create_mode=OpenExisting)
  defer file.close()
  file.at(offset.to_int64()).write(data)
  file.sync()
}

///|
async fn run(
  cmd : String,
  args : Array[String],
  cwd~ : String = @lab.root,
) -> Bytes {
  @process.run(cmd, args, cwd~, stdout=Collect, accepted_exit_code=c => c == 0).stdout_binary()
}

///|
fn u32(data : Bytes, i : Int32) -> Int32 raise {
  guard i >= 0 && i + 4 <= data.length() else { fail("short image header") }
  let mut n = 0
  for k in 0..<4 {
    n = n * 256 + data[i + 3 - k].to_int()
  }
  guard n > 0 && n <= 48 * mib else { fail("invalid payload size") }
  n
}

///|
async fn archive(name : String) -> Bytes {
  let raw = @fs.read_binary(image(name + ".olst"))
  if direct {
    let stream = @fs.read_binary(image(name + ".olup"))
    assert_true(
      stream.length() >= raw.length() - 256 &&
      stream[stream.length() - raw.length() + 256:] == raw[256:],
    )
  }
  let start = 768 + (u32(raw, 260) + 511) / 512 * 512
  guard start < raw.length() else { fail("invalid archive offset") }
  let dir = @fs.tmpdir(prefix="openlepus-archive-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @fs.write_binary(dir + "/system.gz", raw[start:].to_owned())
  run("gzip", ["-dc", dir + "/system.gz"])
}

///|
async fn check_commands(name : String) -> Unit {
  let a = @shared.open_archive(archive(name))
  assert_eq(@shared.audit(a), [])
  let commands = ["/sbin/lepus"]
  let catalog = @fs.read_text(
    @lab.root + "/apps/network/command_catalog/production/help.tsv",
  )
  for row in catalog.trim().split("\n") {
    let program = row.split("\t").to_array()[0].to_owned()
    let admin = program
      is ("network"
      | "manager"
      | "dhcpd"
      | "dnsd"
      | "httpd"
      | "ntpd"
      | "service")
    commands.push((if admin { "/sbin/" } else { "/bin/" }) + program)
  }
  @shared.check_commands(
    a,
    commands,
    @lab.load("aarch64/lepus"),
    @lab.load("aarch64/installed-init"),
    !direct,
  )
  let packages = [
    ("musl", "lib/ld-musl-aarch64.so.1", "/lib/ld-musl-aarch64.so.1"),
    ("nftables", "usr/sbin/nft", "/sbin/nft"),
    ("nftables", "usr/lib/libnftables.so.1.1.0", "/usr/lib/libnftables.so.1"),
    ("gmp", "usr/lib/libgmp.so.10.5.0", "/usr/lib/libgmp.so.10"),
    ("jansson", "usr/lib/libjansson.so.4.14.1", "/usr/lib/libjansson.so.4"),
    ("libmnl", "usr/lib/libmnl.so.0.2.0", "/usr/lib/libmnl.so.0"),
    ("libncursesw", "usr/lib/libncursesw.so.6.5", "/usr/lib/libncursesw.so.6"),
    ("libnftnl", "usr/lib/libnftnl.so.11.6.0", "/usr/lib/libnftnl.so.11"),
    ("readline", "usr/lib/libreadline.so.8.3", "/usr/lib/libreadline.so.8"),
  ]
  if !direct {
    packages.append([
      ("openssl", "usr/bin/openssl", "/usr/bin/openssl"),
      ("libcrypto3", "usr/lib/libcrypto.so.3", "/usr/lib/libcrypto.so.3"),
      ("libssl3", "usr/lib/libssl.so.3", "/usr/lib/libssl.so.3"),
    ])
  }
  let expected = @shared.new_system()
  let pins = @fs.read_text(@lab.root + "/platform/linux/lab.sha256")
  for (pkg, source, target) in packages {
    let found = []
    for line in pins.trim().split("\n") {
      if line.split("  ").to_array() is [sha, file] &&
        file.has_prefix(pkg + "-") {
        found.push((sha.to_owned(), file.to_owned()))
      }
    }
    guard found is [(digest, file)] &&
      !file.contains("/") &&
      file.has_suffix(".apk") else {
      fail("missing pin " + pkg)
    }
    let path = @lab.artifact("apk/" + file)
    assert_eq(@hex.encode(@sha256.sum256(@fs.read_binary(path))), digest)
    let data = run("tar", [
      "--warning=no-unknown-keyword", "-ixOzf", path, source,
    ])
    assert_false(data.is_empty())
    @shared.expect_file(expected, target, 0o100755, data)
  }
  @shared.expect_file(
    expected,
    "/usr/share/licenses/moonnetlink/LICENSE",
    0o100644,
    @fs.read_binary(@lab.root + "/third_party/moonnetlink/LICENSE"),
  )
  @shared.expect_file(
    expected, "/lib/libc.musl-aarch64.so.1", 0o120777, b"ld-musl-aarch64.so.1\x00",
  )
  @shared.check_system(a, expected, commands)
  let paths = a.paths()
  for
    file in [
      "/bin/busybox", "/bin/lsh", "/bin/sh", "/lab", "/router", "/network",
    ] {
    assert_false(paths.contains(file[1:].to_owned()))
  }
  for
    file in [
      "/usr/bin/openssl", "/usr/lib/libcrypto.so.3", "/usr/lib/libssl.so.3",
    ] {
    assert_eq(paths.contains(file[1:].to_owned()), !direct)
  }
  assert_true(@shared.inode(a, "/init") != @shared.inode(a, "/sbin/lepus"))
}

///|
async test "installed system archive uses named hard links" {
  if enabled(production, "production image") {
    check_commands("factory")
  }
}

///|
async test "signed update has no BusyBox dependency" {
  if enabled(
      production && env("UPDATE") == "1",
      "production image and OPENLEPUS_UPDATE=1",
    ) {
    check_commands("test-2")
  }
}

///|
async test "lab reference remains isolated from device images" {
  if enabled(reference, "OPENLEPUS_LAB_REFERENCE=1") {
    assert_true(images.has_suffix("-lab-reference"))
    assert_true(
      @fs.read_text(image("admin/setup.html")).contains("LAB-REFERENCE"),
    )
    assert_true(@shared.audit(@shared.open_archive(archive("factory"))) != [])
  }
}

///|
async test "the factory disk has its own TLS identity outside the portable system slot" {
  let device = region(image("factory.img"), 65536, 65536)
  let data = archive("factory")
  for file in [b"usr/sbin/nginx\x00", b"etc/admin.conf\x00"] {
    assert_true(data.find(file) is None)
  }
  let pin = @lab.identity(images + "/admin", device, [data])
  let id = @fs.read_binary(image("admin/device-id"))
  assert_true(device.find(id) is Some(_))
  assert_true(
    @fs.read_text(image("admin/setup.html")).contains(
      @utf8.decode(id).trim().to_owned() + "<",
    ),
  )
  assert_false(@fs.read_text(@lab.artifact("admin/setup.html")).contains(pin))
  if direct {
    assert_true(device == @fs.read_binary(image("provision/device")))
  }
}

///|
/// MoonBit registers tests before the lab profile is known.
fn enabled(condition : Bool, requirement : String) -> Bool {
  if !condition {
    println("Firmware case skipped (requires " + requirement + ")")
  }
  condition
}
