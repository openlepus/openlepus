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
let shell_profile : String = if env("INSTALLED_DEVELOPMENT") == "1" {
  "development"
} else if env("INSTALLED_MAINTENANCE") == "1" {
  "maintenance"
} else {
  ""
}

///|
let images : String = (if direct { "direct" } else { "efi" }) +
  (if reference {
    "-lab-reference"
  } else if shell_profile != "" {
    "-" + shell_profile
  } else {
    ""
  })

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
  inventory(raw[start:])
}

///|
/// Inspect the signed bytes, including hard links, without creating host
/// device nodes. Use the shared newc inventory checks on the extracted tree.
async fn inventory(root : BytesView) -> Bytes {
  assert_true(root[:4] == b"hsqs"[:])
  let dir = @fs.tmpdir(prefix="openlepus-archive-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @fs.write_binary(dir + "/root.sqfs", root)
  ignore(
    run(
      "unsquashfs",
      [
        "-no-progress", "-d", "tree", "-excludes", "root.sqfs", "dev/console", "dev/null",
      ],
      cwd=dir,
    ),
  )
  run(
    "bash",
    [
      "-eo", "pipefail", "-c", "find . -mindepth 1 -printf '%P\\0' | cpio --null --quiet --owner=0:0 -o -H newc",
    ],
    cwd=dir + "/tree",
  )
}

///|
async fn check_commands(name : String) -> Unit {
  let a = @shared.open_archive(archive(name))
  assert_eq(@shared.audit(a), [])
  @lab.check_catalog(a, "production", "installed-init", !direct)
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
    let a = @shared.open_archive(archive("factory"))
    assert_eq(@shared.audit(a), [])
    for path in ["lab", "usr/sbin/dnsmasq", "usr/sbin/hostapd"] {
      assert_true(a.paths().contains(path), msg=path)
    }
  }
}

///|
async test "the factory disk has its own TLS identity outside the portable system slot" {
  let device = region(image("factory.img"), 65536, 65536)
  let data = archive("factory")
  for file in [b"usr/sbin/nginx\x00", b"etc/admin.conf\x00"] {
    assert_true(data.find(file) is None)
  }
  let seed = inventory(device)
  let pin = @lab.identity(images + "/admin", seed, [data])
  let id = @fs.read_binary(image("admin/device-id"))
  assert_true(seed.find(id) is Some(_))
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
