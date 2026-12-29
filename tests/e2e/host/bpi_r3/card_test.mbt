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
let volume : Int32 = 112 * mib

///|
let profile = "device-hardware-native-shell"

///|
async test "maintenance disk contains the audited native shell archive" {
  let path = @lab.artifact("bpi-r3/hardware-native-shell-disk/sd.img")
  let a = @lab.load("device-hardware-native-shell/boot.cpio")
  assert_eq(@shared.audit(@shared.open_archive(a)), [])
  let expected = @lab.load(profile + "/root.sqfs")
  assert_true(region(path, volume, expected.length()) == expected)
}

///|
async fn overlay(dir : String, fixture : String) -> Unit {
  let disk = dir + "/sd.img"
  let files = if fixture == "missing" {
    @fs.mkdir(dir + "/bin")
    ignore(run("ln", ["-s", "/sbin/not-present", dir + "/bin/lsh"]))
    "bin/lsh\n"
  } else {
    ignore(
      run("clang", [
        "--target=aarch64-linux-musl",
        "-fuse-ld=lld",
        "-Os",
        "-fno-builtin",
        "-fno-stack-protector",
        "-nostdlib",
        "-static",
        "-Wl,-e,_start",
        "tests/e2e/" + fixture + ".c",
        "-o",
        dir + "/fixture",
      ]),
    )
    "fixture\n"
  }
  @fs.write_text(dir + "/files", files)
  let extra = @process.run(
    "cpio",
    ["-o", "-H", "newc", "--owner=0:0", "--quiet"],
    cwd=dir,
    stdin=FromFile(dir + "/files"),
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  ).stdout_binary()
  @fs.write_binary(dir + "/layer.cpio", extra)
  let out = dir + "/test.sqfs"
  ignore(
    run("moon", [
      "run",
      "tools/arm64/rootfs.mbtx",
      "--",
      out,
      @lab.artifact(profile + "/boot.cpio"),
      dir + "/layer.cpio",
    ]),
  )
  let root = @fs.read_binary(out)
  guard root.length() <= 16 * mib else { fail("oversized fixture") }
  patch(disk, volume, root)
  let original = @lab.load(profile + "/root.sqfs")
  fn check(data : Bytes) -> String {
    "mmc read 0x50000000 0x38000 0x" +
    ((data.length() + 511) / 512).to_string(radix=16) +
    " && hash sha256 0x50000000 0x" +
    data.length().to_string(radix=16) +
    " rootdigest && test \"${rootdigest}\" = " +
    digest(data)
  }
  for pos in [0x400000, 0x440000] {
    let env = region(disk, pos, 0x40000)
    assert_eq(le(env, 0), @crc32.checksum(env[5:]).to_int64())
    let body = @utf8.decode(env[5:])
    assert_true(body.contains(check(original)))
    let updated = @utf8.encode(
      body
      .replace_all(old=check(original), new=check(root))
      .replace_all(
        old="init=/init",
        new=if fixture == "missing" { "init=/init" } else { "init=/fixture" },
      ),
    )
    let payload = @buffer.Buffer()
    let len = env.length() - 5
    payload.write_bytesview(updated[:updated.length().min(len)])
    if updated.length() < len {
      payload.write_bytesview(Bytes::make(len - updated.length(), 0))
    }
    let next = @buffer.Buffer()
    next.write_uint_le(@crc32.checksum(payload.to_bytes()))
    next.write_bytesview(env[4:5])
    next.write_bytesview(payload.to_bytes())
    patch(disk, pos, next.to_bytes())
  }
}

///|
fn fields(line : StringView) -> Array[String] {
  line
  .trim()
  .to_owned()
  .replace_all(old="\t", new=" ")
  .split(" ")
  .filter(s => !s.is_empty())
  .map(s => s.to_owned())
  .to_array()
}

///|
async fn mac_at(dir : String, node : String) -> String {
  let file = dir + "/card.dtb"
  let fit = dir + "/board.itb"
  @fs.write_binary(fit, region(dir + "/sd.img", 64 * mib, 8 * mib))
  ignore(run("dumpimage", ["-T", "flat_dt", "-p", "1", "-o", file, fit]))
  let octets = fields(
    @utf8.decode(
      run("fdtget", [
        "-t",
        "bx",
        file,
        "/soc/ethernet@15100000/" + node,
        "mac-address",
      ]),
    )[:],
  )
  assert_eq(octets.length(), 6)
  assert_eq(@string.parse_int(octets[0], radix=16) & 1, 0)
  octets.map(s => if s.length() == 1 { "0" + s } else { s }).join(":")
}
