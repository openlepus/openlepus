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
let volume = 134217728

///|
let profile = "device-hardware-native-shell"

///|
async fn ramdisk(path : String) -> Int32 {
  let h = region(path, volume, 64)
  assert_true(h[:4] == b"\x27\x05\x19\x56"[:])
  let mut size = 0
  for byte in h[12:16] {
    size = size * 256 + byte.to_int()
  }
  guard size > 0 && size <= volume - 64 else { fail("invalid ramdisk length") }
  size
}

///|
async test "maintenance disk contains the audited native shell archive" {
  let dir = @fs.tmpdir(prefix="r3-archive-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  let path = @lab.artifact("bpi-r3/hardware-native-shell-disk/sd.img")
  let a = @lab.load("device-hardware-native-shell/boot.cpio")
  assert_eq(@shared.audit(@shared.open_archive(a)), [])
  @fs.write_binary(dir + "/disk.gz", region(path, volume + 64, ramdisk(path)))
  assert_true(run("gzip", ["-dc", dir + "/disk.gz"]) == a)
}

///|
async fn overlay(dir : String, fixture : String) -> Unit {
  let disk = dir + "/sd.img"
  ignore(ramdisk(disk))
  let archive = @lab.load(profile + "/boot.cpio")
  let files = if fixture == "missing" {
    @fs.mkdir(dir + "/bin")
    ignore(run("ln", ["-s", "/sbin/not-present", dir + "/bin/lsh"]))
    "bin/lsh\n"
  } else {
    ignore(
      run(
        "cpio",
        ["-id", "--quiet", "-F", @lab.artifact(profile + "/boot.cpio"), "init"],
        cwd=dir,
      ),
    )
    @fs.rename(dir + "/init", dir + "/init.real")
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
        dir + "/init",
      ]),
    )
    "init.real\ninit\n"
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
  @fs.write_binary(dir + "/overlay", @lab.join_bytes([archive, extra]))
  let gz = run("gzip", ["-9nc", dir + "/overlay"])
  guard gz.length() <= volume - 64 else { fail("oversized ramdisk") }
  patch(disk, volume, ramdisk_header(gz))
  patch(disk, volume + 64, gz)
  let sectors = ((gz.length() + 575) / 512).to_string(radix=16)
  for pos in [0x400000, 0x440000] {
    let env = region(disk, pos, 0x40000)
    let crc = @buffer.Buffer()
    crc.write_uint_le(@crc32.checksum(env[5:]))
    assert_true(env[:4] == crc.to_bytes()[:])
    guard env[5:].find(b"\x00") is Some(n) else { fail("missing boot command") }
    let command = @utf8.decode(env[5:5 + n])
    let prefix = "mmc read 0x50000000 0x40000 0x"
    guard command.find(prefix) is Some(i) else { fail("missing ramdisk load") }
    let start = i + prefix.length()
    let mut stop = start
    while stop < command.length() && command[stop] is ('0'..<='9' | 'a'..<='f') {
      stop += 1
    }
    assert_true(stop > start)
    let mut end = env.length()
    while end > 5 + n && env[end - 1] == 0 {
      end -= 1
    }
    let payload = @buffer.Buffer()
    payload.write_bytesview(env[5:5 + start])
    payload.write_bytesview(@utf8.encode(sectors))
    payload.write_bytesview(env[5 + stop:end])
    let padding = env.length() - 5 - payload.to_bytes().length()
    assert_true(padding >= 2)
    payload.write_bytesview(Bytes::make(padding, 0))
    let next = @buffer.Buffer()
    next.write_uint_le(@crc32.checksum(payload.to_bytes()))
    next.write_bytesview(env[4:5])
    next.write_bytesview(payload.to_bytes())
    patch(disk, pos, next.to_bytes())
  }
}

///|
fn ramdisk_header(gz : Bytes) -> Bytes {
  let header = @buffer.Buffer()
  header.write_uint_be(0x27051956)
  header.write_bytesview(Bytes::make(8, 0))
  header.write_int_be(gz.length())
  header.write_bytesview(Bytes::make(8, 0))
  header.write_uint_be(@crc32.checksum(gz))
  header.write_bytesview(b"\x05\x16\x03\x01")
  header.write_bytesview(Bytes::make(32, 0))
  let h = header.to_bytes()
  let out = @buffer.Buffer()
  out.write_bytesview(h[:4])
  out.write_uint_be(@crc32.checksum(h))
  out.write_bytesview(h[8:])
  out.to_bytes()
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
  @fs.write_binary(file, region(dir + "/sd.img", 256 * 1048576, 2 * 1048576))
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
