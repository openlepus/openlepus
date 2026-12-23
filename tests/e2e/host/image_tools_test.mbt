///|
/// Keep the same owner-only creation mask as the firmware builder.
async fn image_tool(args : Array[String]) -> Run {
  run(
    "bash",
    [
      "-c", "umask 077; exec moon run tools/image.mbtx -- \"$@\"", "image", ..args,
    ],
  )
}

///|
async fn resize(path : String, size : Int32) -> Unit {
  ignore(run("truncate", ["-s", size.to_string(), path]).ok())
}

///|
async test "provision preserves the seed and orders nonempty sectors across filesystem boundaries" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  @fs.mkdir(d + "/installer")
  let key = "-----BEGIN PUBLIC KEY-----\nabc/+\n-----END PUBLIC KEY-----\n"
  let code = "0123456789abcdef"
  @fs.write_text(d + "/update.pub", key.replace_all(old="\n", new="\r\n"))
  @fs.write_text(d + "/approval", code + "\n")
  @fs.write_binary(d + "/device", Bytes::make(65536, 9))
  @fs.write_binary(d + "/mbr", Bytes::make(512, 254))
  for (name, size) in [("data", 16 << 20), ("settings", 32 << 20)] {
    let path = d + "/" + name
    @fs.write_binary(path, Bytes::make(512, 1))
    resize(path, size - 512)
    @fs.write_binary(path, Bytes::make(512, 2), append=true)
  }
  let paths = ["seed.h", "approval.h", "installer/anchor.mbt"]
  for path in paths {
    @fs.write_text(d + "/" + path, "old")
    @fs.chmod(d + "/" + path, 0o644)
  }
  let args = ["provision", d, d]
  ignore(image_tool(args).ok())
  assert_eq(
    @fs.read_text(d + "/installer/anchor.mbt"),
    "///|\nlet trust_anchor : String = " +
    s(key).stringify(escape_slash=false) +
    "\n",
  )
  assert_eq(
    @fs.read_text(d + "/approval.h"),
    "static const unsigned char approval[16] = {48,49,50,51,52,53,54,55,56,57,97,98,99,100,101,102};\n",
  )
  let seed = StringBuilder()
  seed.write_string(
    "static const unsigned char device[65536] = {\n" +
    ("9,".repeat(512) + "\n").repeat(128) +
    "};\n",
  )
  seed.write_string(
    "static const unsigned char mbr[512] = {\n" + "254,".repeat(512) + "\n};\n",
  )
  seed.write_string(
    "static const struct { unsigned lba; unsigned char data[512]; } filesystems[] = {\n",
  )
  for i, lba in [2048, 34815, 34816, 100351] {
    let n = (1 + i % 2).to_string()
    seed.write_string("{\{lba},{" + (n + ",").repeat(511) + n + "}},\n")
  }
  seed.write_string("};\n")
  let digest = @sha256.sum256(@utf8.encode(seed.to_string()))
  assert_eq(@sha256.sum256(@fs.read_binary(d + "/seed.h")), digest)
  for path in paths {
    assert_eq(mode(d + "/" + path), "600")
  }
  resize(d + "/settings", (32 << 20) - 1)
  assert_true(image_tool(args).err.contains("Unexpected size for settings"))
  assert_eq(@sha256.sum256(@fs.read_binary(d + "/seed.h")), digest)
  @fs.write_text(d + "/approval", code.to_upper())
  let bad = image_tool(args)
  assert_true(bad.err.contains("Expected per-device approval code"))
  assert_false(bad.err.contains(code.to_upper()))
  @fs.write_text(d + "/update.pub", "invalid")
  assert_true(image_tool(args).err.contains("Expected an RSA public key"))
}

///|
async fn verify_signature(
  dir : String,
  content : Bytes,
  sig : BytesView,
) -> Unit {
  @fs.write_binary(dir + "/signed", content)
  @fs.write_binary(dir + "/signature", sig)
  ignore(
    run(
      "openssl",
      [
        "dgst", "-sha256", "-verify", "public.pem", "-signature", "signature", "signed",
      ],
      cwd=dir,
    ).ok(),
  )
}

///|
async test "sign preserves EFI and direct slots and authenticates the complete OLUP block table" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  ignore(
    run(
      "openssl",
      [
        "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out",
        "signing.pem",
      ],
      cwd=d,
    ).ok(),
  )
  ignore(
    run(
      "openssl",
      ["pkey", "-in", "signing.pem", "-pubout", "-out", "public.pem"],
      cwd=d,
    ).ok(),
  )
  let block = 128 * 1024
  let kernel = Bytes::make(block + 1, 0x4b)
  let body = Bytes::make(512, 0x41)
  @fs.write_binary(d + "/kernel", kernel)
  @fs.write_binary(d + "/archive", body)
  let version = "test_2.1"
  let output = d + "/" + version
  async fn sign(profile : String) -> Run {
    image_tool(["sign", d + "/kernel", d + "/archive", version, d, d, profile])
  }
  for profile in ["--efi", "--direct"] {
    ignore(sign(profile).ok())
    let buf = @buffer.Buffer()
    buf.write_bytesview(b"OLST")
    buf.write_int_le(kernel.length())
    buf.write_int_le(body.length())
    buf.write_bytesview(b"virt-a64")
    if profile == "--direct" {
      buf.write_bytesview(b"OLIM")
      buf.write_bytesview(Bytes::make(8, 0))
      buf.write_bytesview(@sha256.sum256(kernel))
      buf.write_bytesview(@sha256.sum256(body))
      buf.write_string_utf8(version)
    }
    buf.write_bytesview(Bytes::make(512 - buf.length(), 0))
    let header = buf.to_bytes()
    let system = concat([header, kernel, Bytes::make(511, 0), body])
    let slot = @fs.read_binary(output + ".olst")
    assert_eq(mode(output + ".olst"), "600")
    assert_true(slot[256:] == system[:])
    verify_signature(d, system, slot[:256])
    if profile == "--efi" {
      assert_false(@fs.exists(output + ".olup"))
      continue
    }
    let manifest = concat([
      b"OLUP",
      header[4:].to_owned(),
      @sha256.sum256(system[:block]),
      @sha256.sum256(system[block:]),
    ])
    let stream = @fs.read_binary(output + ".olup")
    assert_eq(mode(output + ".olup"), "600")
    let end = 256 + manifest.length()
    assert_true(stream[256:end] == manifest[:])
    assert_true(stream[end:] == slot[256:])
    verify_signature(d, manifest, stream[:256])
  }
  for length in [0, 513, (31 << 20) + 512] {
    resize(d + "/archive", length)
    assert_true(
      sign("--direct").err.contains("Invalid kernel or padded archive size"),
    )
  }
  resize(d + "/archive", 512)
  for length in [0, (16 << 20) + 1] {
    resize(d + "/kernel", length)
    assert_true(
      sign("--efi").err.contains("Invalid kernel or padded archive size"),
    )
  }
}
