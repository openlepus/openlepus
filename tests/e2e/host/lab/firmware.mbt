///|
pub async fn media_read(
  port : String,
  attached : Bool,
  count? : Int32,
  pause? : Bool,
) -> Int64 {
  @async.with_timeout(5000, () => {
    let socket = @socket.Tcp::connect(@socket.Addr::parse("127.0.0.1:" + port))
    defer socket.close()
    async fn read() -> Json {
      guard socket.read_until(b"\n") is Some(line) else {
        fail("monitor closed")
      }
      @json.parse(@utf8.decode(line))
    }
    async fn query(cmd : String) -> Json {
      let req : Json = { "execute": Json::string(cmd) }
      socket.write(@utf8.encode(req.stringify() + "\n"))
      for ;; {
        match read() {
          { "return": value, .. } => break value
          { "event": _, .. } => continue
          _ => fail("monitor rejected " + cmd)
        }
      }
    }
    assert_true(read() is { "QMP": _, .. })
    ignore(query("qmp_capabilities"))
    if pause is Some(stop) {
      ignore(query(if stop { "stop" } else { "cont" }))
    }
    guard query("query-block") is Array(devices) else {
      fail("missing block inventory")
    }
    assert_eq(devices.length(), count.unwrap_or(if attached { 1 } else { 0 }))
    for dev in devices {
      assert_true(dev is { "inserted": { "ro": true, .. }, .. })
    }
    if !attached {
      assert_eq(query("query-named-block-nodes"), [])
    }
    guard query("query-blockstats") is Array(stats) else {
      fail("missing media stats")
    }
    let mut total = 0L
    for row in stats {
      guard row is { "stats": { "rd_bytes": Number(n, ..), .. }, .. } else {
        fail("missing byte count")
      }
      total += n.to_int64()
    }
    total
  })
}

///|
pub async fn sizes(name : String) -> (Int32, Int32) {
  let data = load(name + ".efi")
  fn word(i : Int32) -> Int32 {
    data[i].to_int() + 256 * data[i + 1].to_int()
  }
  fn dword(i : Int32) -> Int32 {
    word(i) + 65536 * word(i + 2)
  }
  let pe = dword(60)
  assert_eq(dword(pe), 0x4550)
  assert_eq(word(pe + 4), 0xaa64)
  let h = pe + 24
  assert_eq(word(h), 0x20b)
  assert_eq(word(h + 68), 10)
  assert_true(dword(h + 108) >= 2)
  assert_true(data[h + 120:h + 128] == Bytes::make(8, 0)[:])
  (data.length(), dword(h + 56))
}

///|
pub async fn damaged_disk(path : String) -> Unit {
  ignore(
    @process.run("truncate", ["-s", "145M", path], accepted_exit_code=c => {
      c == 0
    }),
  )
  let f = @fs.open(path, mode=WriteOnly, create_mode=OpenExisting)
  defer f.close()
  fn le(n : Int32) -> Bytes {
    Bytes::from_array([
      n.to_byte(),
      (n >> 8).to_byte(),
      (n >> 16).to_byte(),
      (n >> 24).to_byte(),
    ])
  }
  for i, (start, size) in [(2048, 32768), (34816, 65536), (100352, 196608)] {
    f
    .at((450 + 16 * i).to_int64())
    .write(join_bytes([b"\x83\x00\x00\x00", le(start), le(size)]))
  }
  f.at(510L).write(b"\x55\xaa")
  f.at(5120L).write(b"OLRCvirt-a64")
}
