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
  let archive = if rescue {
    "device-tf-local"
  } else {
    "device-tf-local-native-shell"
  }
  let gz = run("gzip", ["-n", "-3", "-c", @lab.artifact(archive + "/boot.cpio")])
  assert_true(payload("ramdisk", gz) == gz && payload("dtb", dtb) == dtb)
}

///|
async test "Compact SD rescue" {
  compact("rescue")
}

///|
async test "Compact SD native-shell" {
  compact("native-shell")
}
