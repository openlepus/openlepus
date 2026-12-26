///|
fn digest(data : Bytes) -> String {
  @hex.encode(@sha256.sum256(data))
}

///|
async fn compact(kind : String) -> Unit {
  let path = @lab.artifact("bpi-r3/compact-" + kind + "-disk/sd.img")
  let dir = @fs.tmpdir(prefix="compact-r3-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  ignore(gpt(path, 240L * 1048576L, compact=true))
  fresh_state(dir, path)
  let pins = @fs.read_text(@lab.root + "/platform/boards/bpi-r3/compact.sha256")
  assert_eq(
    pins.trim().to_owned(),
    digest(region(path, 34 * 512, 205204)) +
    "  bl2.img\n" +
    digest(region(path, 13312 * 512, 1177284)) +
    "  u-boot.fip",
  )
  let rescue = kind == "rescue"
  for offset in [0x400000, 0x440000] {
    let env = region(path, offset, 0x40000)
    assert_eq(le(env, 0), @crc32.checksum(env[5:]).to_int64())
    assert_true(env.find(b"bootm 0x58000000") is Some(_))
    assert_true(
      env.find(
        b"root=/dev/mmcblk0p9 rootwait rootfstype=squashfs ro init=/init",
      )
      is Some(_),
    )
    assert_eq(env.find(b"bootefi ") is Some(_), rescue)
  }
  let boot = "bpi-r3/kernel/out/arch/arm64/boot/"
  let dtb = @lab.load(boot + "dts/mediatek/mt7986a-bananapi-bpi-r3-sd.dtb")
  if rescue {
    let efi = @lab.load("rescue.efi")
    assert_true(region(path, 12 * mib, efi.length()) == efi)
    assert_true(region(path, 20 * mib, dtb.length()) == dtb)
  } else {
    assert_true(region(path, 12 * mib, 10 * mib) == Bytes::make(10 * mib, 0))
  }
  let length = be(region(path, 64 * mib, 8), 4)
  assert_true(length > 0 && length <= 8 * mib)
  let fit = region(path, 64 * mib, length)
  let itb = dir + "/router.itb"
  @fs.write_binary(itb, fit)
  async fn payload(name : String, prefix : Bytes) -> Bytes {
    guard fit.find(prefix) is Some(i) && i >= 12 && be(fit, i - 12) == 3 else {
      fail("missing FIT property " + name)
    }
    let n = be(fit, i - 8)
    assert_true(n > 0 && n <= fit.length() - i)
    let data = fit[i:i + n].to_owned()
    let hash = inspect("fdtget", [
      "-t",
      "bx",
      itb,
      "/images/" + name + "/hash-1",
      "value",
    ])
    let expected = hash
      .trim()
      .split(" ")
      .map(s => if s.length() == 1 { "0" + s.to_owned() } else { s.to_owned() })
      .to_array()
      .join("")
    assert_eq(digest(data), expected)
    data
  }
  let kernel = payload("kernel", b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\xff")
  @fs.write_binary(dir + "/kernel.gz", kernel)
  let image = @lab.load(boot + "Image")
  assert_true(
    image.length() <= 64 * mib &&
    run("gzip", ["-dc", dir + "/kernel.gz"]) == image,
  )
  assert_true(payload("dtb", dtb) == dtb)
  assert_false(inspect("fdtget", ["-l", itb, "/images"]).contains("ramdisk"))
  let root = dir + "/root.sqfs"
  let header = region(path, 112 * mib, 96)
  assert_true(header[:4] == b"hsqs"[:])
  assert_eq(le(header, 12), 131072L)
  assert_eq(le(header, 20, n=2), 6L) // Zstandard
  let used = le(header, 40, n=8)
  assert_true(used > 96L && used <= 16L * 1048576L)
  @fs.write_binary(root, region(path, 112 * mib, used.to_int()))
  let program = if rescue { "lepus" } else { "lepus-maintenance" }
  let bin = @lab.load("aarch64/" + program)
  assert_true(
    run("unsquashfs", ["-cat", root, "init"]) == @lab.load("aarch64/board-init"),
  )
  let dest = dir + "/files"
  ignore(
    run("unsquashfs", [
      "-no-progress", "-d", dest, root, "sbin/lepus", "sbin/dnsd",
    ]),
  )
  let program_path = dest + "/sbin/lepus"
  assert_true(@fs.read_binary(program_path) == bin)
  assert_eq(
    inspect("stat", ["-c", "%i", program_path]),
    inspect("stat", ["-c", "%i", dest + "/sbin/dnsd"]),
  )
}

///|
async test "Compact SD rescue" {
  compact("rescue")
}

///|
async test "Compact SD native-shell" {
  compact("native-shell")
}

///|
async test "Compact SD keeps its wired identity across cold boots and read-only Rescue" {
  card(
    "compact-rescue",
    dir => {
      // The emulated SD controller needs a power-of-two capacity. Only
      // enlarge the disposable copy. The disk tests check the original GPT.
      let path = dir + "/sd.img"
      ignore(run("truncate", ["-s", "256M", path]))
      ignore(run("sgdisk", ["-e", path]))
      let first = cold(dir)
      let before = run("sha256sum", [path])
      boot(dir, b => b.read_only(false), rescue=true, manual=true, web=true)
      assert_true(before == run("sha256sum", [path]))
      assert_true(first == cold(dir))
      patch(path, 112 * mib, b"BAD!")
      let damaged = run("sha256sum", [path])
      boot(
        dir,
        b => b.read_only(false),
        fixture="damaged-root",
        rescue=true,
        web=true,
      )
      assert_true(damaged == run("sha256sum", [path]))
    },
    deadline=240000,
  )
}
