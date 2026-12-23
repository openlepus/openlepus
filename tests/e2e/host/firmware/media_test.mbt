///|
/// The offline test firmware consumes a staged request from guest RAM.
/// Never attach a real disk to this fixture.
priv struct Media {
  dir : String
  factory : Bytes
  trial : Bytes
}

///|
fn media_file(name : String) -> String {
  @lab.artifact("direct/" + name)
}

///|
async fn with_media(test_case : async (Media) -> Unit) -> Unit {
  let dir = @fs.tmpdir(prefix="openlepus-media-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  test_case({
    dir,
    factory: @fs.read_binary(media_file("factory.olst")),
    trial: @fs.read_binary(media_file("test-2.olst")),
  })
}

///|
async fn Media::blank(
  self : Media,
  name : String,
  size~ : Int32 = 145,
) -> String {
  let path = self.dir + "/" + name
  ignore(run("truncate", ["-s", size.to_string() + "M", path]))
  path
}

///|
async fn digest(
  path : String,
  start~ : Int32 = 0,
  end~ : Int32 = 145 * mib,
) -> Bytes {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let hash = @sha256.Sha256()
  for i = start; i < end; i = i + mib {
    hash.update(file.at(i.to_int64()).read_exactly(mib.min(end - i)))
  }
  hash.finish()
}

///|
fn little(n : Int32) -> Bytes {
  Bytes::from_array([
    n.to_byte(),
    (n >> 8).to_byte(),
    (n >> 16).to_byte(),
    (n >> 24).to_byte(),
  ])
}

///|
async fn Media::apply(
  self : Media,
  disks : Array[String],
  bundle : BytesView,
  action : Int32,
  expected : Int32,
  interrupt~ : Int32 = 0,
) -> Unit {
  let request = self.dir + "/request"
  @fs.write_binary(
    request,
    @lab.join_bytes([
      little(bundle.length()),
      little(action),
      little(interrupt),
      little(0),
      bundle.to_owned(),
    ]),
  )
  let efi = @env.get_env_var("OPENLEPUS_RESCUE_FIRMWARE").unwrap_or(env("EFI"))
  guard efi != "" else { fail("Set OPENLEPUS_RESCUE_FIRMWARE") }
  let args = [
    "-machine",
    "virt,acpi=off",
    "-cpu",
    "cortex-a57",
    "-accel",
    "tcg",
    "-m",
    "512",
    "-nodefaults",
    "-display",
    "none",
    "-serial",
    "stdio",
    "-monitor",
    "none",
    "-no-reboot",
    "-bios",
    efi,
    "-device",
    "virtio-rng-device",
    "-device",
    "loader,file=" + request + ",addr=0x48000000,force-raw=on",
    "-kernel",
    @lab.artifact("media-test.efi"),
  ]
  for i, path in disks {
    assert_true(path.has_prefix(self.dir + "/"))
    let id = "d" + i.to_string()
    args.append([
      "-drive",
      "file=" + path + ",format=raw,if=none,id=" + id,
      "-device",
      "virtio-blk-device,drive=" + id,
    ])
  }
  let log = @async.with_timeout(90000, () => {
    @utf8.decode_lossy(run("qemu-system-aarch64", args))
  })
  assert_true(log.contains("PROBE PASS"))
  for s in ["Starting kernel", "Linux version", "panic"] {
    assert_false(log.contains(s))
  }
  guard log.split_once("MEDIA RESULT ") is Some((_, tail)) else {
    fail("missing media result")
  }
  assert_eq(
    @string.parse_int(
      tail.trim().split("\n").to_array()[0].trim().split(" ").to_array()[0],
      radix=10,
    ),
    expected,
  )
  if action == 1 && expected == 0 {
    assert_true(log.contains("peak bytes "))
  }
}

///|
async test "independent provisioned EFI has no PE imports and carries its notices" {
  assert_eq(
    @utf8.decode(run("stat", ["-c", "%a", @lab.artifact("media-test.efi")])).trim(),
    "600",
  )
  ignore(@lab.sizes("media-test"))
  let dir = @lab.artifact("media-test.licenses")
  assert_true(@fs.read_text(dir + "/NOTICE").contains("Apache-2.0 is selected"))
  for
    name in [
      "Apache-2.0.txt", "MoonBit-Core.NOTICE", "GNU-EFI.copyright", "Mbed-TLS.LICENSE",
      "Proton-RSA.moon.mod", "Proton-PKI.moon.mod",
    ] {
    assert_false(@fs.read_binary(dir + "/" + name).is_empty())
  }
  for name in @utf8.decode(run("find", [dir, "-printf", "%P\\n"])).split("\n") {
    assert_false(
      name.contains("seed.h") ||
      name.contains("signing") ||
      name.contains("approval") ||
      name.has_suffix(".pem") ||
      name.has_suffix(".key"),
    )
  }
}

///|
async test "OLUP authenticates the header and ordered hashes of the exact boot slot" {
  with_media(m => {
    for (name, bundle) in [("factory", m.factory), ("test-2", m.trial)] {
      let wire = @fs.read_binary(media_file(name + ".olup"))
      let n = bundle.length() - 256
      let count = (n + block - 1) / block
      let prefix = 768 + count * 32
      assert_eq(wire.length(), prefix + n)
      let manifest = wire[256:prefix].to_owned()
      assert_true(
        manifest[:4] == b"OLUP"[:] && manifest[4:512] == bundle[260:768],
      )
      let sig = m.dir + "/signature"
      @fs.write_binary(sig, wire[:256])
      for i in [-1, 12, 96, 512, manifest.length() - 1] {
        let path = m.dir + "/manifest"
        @fs.write_binary(path, if i < 0 { manifest } else { flip(manifest, i) })
        let result = @process.run(
          "openssl",
          [
            "dgst",
            "-sha256",
            "-verify",
            media_file("provision/update.pub"),
            "-signature",
            sig,
            path,
          ],
          stdout=Collect,
          stderr=Collect,
          accepted_exit_code=_ => true,
        )
        assert_eq(result.exit_code, if i < 0 { 0 } else { 1 })
      }
      assert_true(wire[prefix:] == bundle[256:])
      for i in 0..<count {
        let chunk = wire[prefix + i * block:(prefix + (i + 1) * block).min(
            wire.length(),
          )]
        let expected = manifest[512 + i * 32:544 + i * 32]
        assert_true(
          @sha256.sum256(chunk)[:] == expected &&
          @sha256.sum256(chunk[1:])[:] != expected,
        )
      }
    }
  })
}

///|
async test "portable bundles exclude the per-device archive" {
  with_media(m => {
    let seed = @fs.read_binary(media_file("provision/device"))
    for bundle in [m.factory, m.trial] {
      let start = 768 + (u32(bundle, 260) + 511) / 512 * 512
      let file = m.dir + "/system.gz"
      @fs.write_binary(file, bundle[start:])
      let data = run("gzip", ["-dc", file])
      for
        name in [
          "etc/admin.key", "etc/admin.crt", "etc/device-id", "etc/calibration", "etc/update.pub",
          "run/wifi/initial",
        ] {
        let key = @utf8.encode(name + "\u0000")
        assert_true(seed.find(key) is Some(_) && data.find(key) is None)
      }
      assert_true(
        seed.find(b"etc/admin.users\x00") is None &&
        data.find(b"-----BEGIN PRIVATE KEY-----") is None,
      )
    }
  })
}

///|
async test "target must be unique, supported and blank or a matching provisioned board" {
  with_media(m => {
    let path = m.blank("first")
    let second = m.blank("second")
    let empty = digest(path)
    m.apply([], m.factory, 1, 3)
    m.apply([path, second], m.factory, 1, 3)
    assert_eq(digest(path), empty)
    assert_eq(digest(second), empty)
    let legacy = m.blank("legacy", size=193)
    patch(legacy, 450, b"\xef")
    let old = digest(legacy, end=193 * mib)
    m.apply([legacy], m.factory, 1, 3)
    assert_eq(digest(legacy, end=193 * mib), old)
    patch(path, 75 * mib, b"\x01")
    let unknown = digest(path)
    m.apply([path], m.factory, 1, 4)
    assert_eq(digest(path), unknown)
    for
      (offset, value) in [
        (65536, 1),
        (4608, 65),
        (5120, 0),
        (5123, 49),
        (450, 239),
      ] {
      ignore(run("cp", ["--sparse=always", media_file("factory.img"), second]))
      patch(second, offset, Bytes::from_array([value.to_byte()]))
      let before = digest(second)
      m.apply([second], m.trial, 2, 4)
      assert_eq(digest(second), before)
    }
  })
}

///|
async test "firmware rejects unauthorised or malformed media before writing" {
  with_media(m => {
    let path = m.blank("reject")
    let before = digest(path)
    m.apply([path], m.factory, 0, 1)
    assert_eq(digest(path), before)
    let other = m.dir + "/other.pem"
    ignore(
      @process.run(
        "openssl",
        ["genrsa", "-out", other, "2048"],
        stderr=Collect,
        accepted_exit_code=c => c == 0,
      ),
    )
    let body = m.factory[256:].to_owned()
    let file = m.dir + "/body"
    for
      (offset, data) in [
        (-1, b""),
        (12, b"virt-x64"),
        (20, b"OLI0"),
        (4, little(-1)),
        (8, little(32506368)),
        (512, Bytes::from_array([body[512] ^ 1])),
        (body.length() - 1, Bytes::from_array([body[body.length() - 1] ^ 1])),
      ] {
      @fs.write_binary(file, body)
      if offset >= 0 {
        patch(file, offset, data)
      }
      let sig = run("openssl", [
        "dgst",
        "-sha256",
        "-sign",
        if offset < 0 {
          other
        } else {
          media_file("signing.pem")
        },
        file,
      ])
      m.apply([path], @lab.join_bytes([sig, @fs.read_binary(file)]), 1, 2)
      assert_eq(digest(path), before)
    }
    for
      b in [
        m.factory[:100].to_owned(),
        m.factory[:m.factory.length() - 512].to_owned(),
        @lab.join_bytes([m.factory, Bytes::make(512, 0)]),
      ] {
      m.apply([path], b, 1, 2)
      assert_eq(digest(path), before)
    }
  })
}

///|
async test "interrupted install retries only identical media and activates last" {
  with_media(m => {
    let path = m.blank("install")
    let factory = media_file("factory.img")
    m.apply([path], m.factory, 1, 5, interrupt=40)
    assert_true(region(path, 4096, 1024) == Bytes::make(1024, 0))
    let partial = digest(path)
    m.apply([path], m.trial, 1, 4)
    assert_eq(digest(path), partial)
    patch(path, 144 * mib, b"*")
    let changed = digest(path)
    m.apply([path], m.factory, 1, 4)
    assert_eq(digest(path), changed)
    patch(path, 144 * mib, b"\x00")
    for part in [5, 6, 7] {
      m.apply([path], m.factory, 1, 5, interrupt=part)
      assert_true(
        region(path, slot_a, m.factory.length() - 256)[:] == m.factory[256:],
      )
      for (offset, stage) in [(5120, 5), (0, 6)] {
        assert_eq(
          region(path, offset, 512),
          if part > stage {
            region(factory, offset, 512)
          } else {
            Bytes::make(512, 0)
          },
        )
      }
      assert_true(region(path, 4096, 1024) == Bytes::make(1024, 0))
    }
    m.apply([path], m.factory, 1, 0)
    for (a, b) in [(0, 5632), (6144, 145 * mib)] {
      assert_eq(digest(path, start=a, end=b), digest(factory, start=a, end=b))
    }
    let installed = digest(path)
    m.apply([path], m.factory, 1, 4)
    assert_eq(digest(path), installed)
  })
}

///|
async fn repair_media(active : String) -> Unit {
  with_media(m => {
    let path = m.dir + "/repair"
    let factory = media_file("factory.img")
    ignore(run("cp", ["--sparse=always", factory, path]))
    let (next, start, part) = if active == "A" {
      ("B", slot_b, 8)
    } else {
      ("A", slot_a, 7)
    }
    patch(path, 4096, @utf8.encode(active + "OK!"))
    if active == "B" {
      patch(path, slot_b, m.factory[256:])
    }
    patch(path, 48 * mib, b"retained")
    async fn protected_data() -> Array[Bytes] {
      [
        digest(path, end=4608),
        digest(path, start=5120, end=start),
        digest(path, start=start + m.trial.length() - 256),
      ]
    }
    let before = protected_data()
    for stop in [40, part, 0] {
      m.apply([path], m.trial, 2, if stop == 0 { 0 } else { 5 }, interrupt=stop)
      assert_eq(protected_data(), before)
      if stop != 40 {
        assert_true(
          region(path, start, m.trial.length() - 256)[:] == m.trial[256:],
        )
      }
      let expected = if stop == 0 {
        @lab.join_bytes([@utf8.encode(next + "OK!"), Bytes::make(508, 0)])
      } else {
        region(factory, 4608, 512)
      }
      assert_eq(region(path, 4608, 512), expected)
    }
    let pending = digest(path)
    m.apply([path], m.factory, 2, 4)
    assert_eq(digest(path), pending)
  })
}

///|
async test "repair protects identity, settings and confirmed A" {
  repair_media("A")
}

///|
async test "repair protects identity, settings and confirmed B" {
  repair_media("B")
}
