///|
async fn Board::history(self : Board, seed : Bool) -> Unit {
  let file = self.dir + "/data.ext4"
  @fs.write_binary(file, region(self.disk, mib, 16 * mib))
  if seed {
    @fs.write_text(self.dir + "/sample", @hex.encode(@env.rand(32).unwrap()))
    ignore(
      run(
        "debugfs",
        ["-w", "-R", "write sample /history", "data.ext4"],
        cwd=self.dir,
      ),
    )
    let data = @fs.read_binary(file)
    assert_eq(data.length(), 16 * mib)
    patch(self.disk, mib, data)
  }
  assert_true(
    run("debugfs", ["-R", "cat /history", file]) ==
    @fs.read_binary(self.dir + "/sample"),
  )
}

///|
async fn Board::seed(self : Board, reset : Bool) -> Unit {
  let seed = self.dir + "/seed"
  @fs.mkdir(seed)
  if reset {
    let secret = @hex.encode(@env.rand(16).unwrap())
    let wireless : Json = {
      "enabled": true,
      "ssid": "Before-Reset",
      "password": Json::string(secret),
    }
    @fs.write_text(seed + "/wireless", wireless.stringify())
  }
  let subnet = if reset { "10.42.0." } else { "10.42.7." }
  let settings : Json = {
    "wan_mode": "Static",
    "wan": "192.0.2.2",
    "wan_prefix": 24,
    "gateway": "192.0.2.1",
    "resolver": "192.0.2.1",
    "lan": Json::string(subnet + "1"),
    "lan_prefix": 24,
    "first": Json::string(subnet + "100"),
    "last": Json::string(subnet + (if reset { "149" } else { "150" })),
    "allow_http": true,
  }
  @fs.write_text(seed + "/settings", settings.stringify())
  let file = self.dir + "/settings"
  ignore(run("mkfs.ext4", ["-q", "-F", "-d", seed, file, "32M"]))
  patch(self.disk, 17 * mib, @fs.read_binary(file))
}

///|
async fn digest(
  path : String,
  start~ : Int32 = 0,
  end~ : Int32 = 145 * mib,
) -> Bytes {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  // Keep exact reads, including unaligned boundaries and short-read failures.
  // Stream each region through one independent host SHA-256 implementation.
  let mut result = b""
  @async.with_task_group(group => {
    let hash = @process.spawn(
      group,
      "openssl",
      ["dgst", "-sha256", "-binary"],
      stdin=FeedFromParent,
      stdout=Collect,
    )
    for i = start; i < end; i = i + mib {
      hash.stdin.write(file.at(i.to_int64()).read_exactly(mib.min(end - i)))
    }
    hash.stdin.close()
    result = hash.stdout.read_all()
    assert_eq(hash.wait(), 0)
  })
  assert_eq(result.length(), 32)
  result
}

///|
async fn Board::slot_digest(self : Board, offset : Int32) -> Bytes {
  digest(self.disk, start=offset, end=offset + 48 * mib)
}

///|
async fn Board::identity(self : Board, verify_tls~ : Bool = false) -> Bytes {
  let id = region(self.disk, 65536, 65536)
  let contents = inventory(id)
  if verify_tls {
    ignore(@lab.identity(images + "/admin", contents, []))
  }
  assert_true(
    contents.find(b"etc/device-id") is Some(_) &&
    contents.find(b"sim-radio-v1") is Some(_),
  )
  if direct {
    id
  } else {
    @lab.join_bytes([id, self.slot_digest(145 * mib)])
  }
}

///|
async fn Board::slots(self : Board) -> Array[Bytes] {
  [self.slot_digest(slot_a), self.slot_digest(slot_b)]
}

///|
fn flip(data : Bytes, offset : Int32) -> Bytes raise {
  guard offset >= 0 && offset < data.length() else {
    fail("bad mutation offset")
  }
  @lab.join_bytes([
    data[:offset].to_owned(),
    Bytes::from_array([data[offset] ^ 1]),
    data[offset + 1:].to_owned(),
  ])
}

///|
async fn Board::bad_uploads(self : Board) -> Unit {
  let head = b"OLST\x00\x02\x00\x00\x00\x02\x00\x00"
  let tail = @lab.join_bytes([Bytes::make(492, 0), b"MZ", Bytes::make(1022, 0)])
  let bad = @lab.join_bytes([head, b"other-hw", tail])
  @fs.write_binary(self.dir + "/interrupted.olst", bad)
  let sig = run("openssl", [
    "dgst",
    "-sha256",
    "-sign",
    image("signing.pem"),
    self.dir + "/interrupted.olst",
  ])
  @fs.write_binary(self.dir + "/bad.olst", @lab.join_bytes([sig, bad]))
  @fs.write_binary(
    self.dir + "/invalid.olst",
    @lab.join_bytes([sig, head, b"virt-a64", tail]),
  )
}
