///|
/// Give firmware an explicit disk boot target when network peers are
/// attached. Direct EFI starts from -kernel and uses the disk for state.
pub fn installed_drive(direct~ : Bool) -> String {
  if direct {
    "virtio-blk-device,drive=state"
  } else {
    "virtio-blk-device,drive=state,bootindex=1"
  }
}

///|
pub struct MediaMonitor {
  socket : @socket.Tcp
}

///|
pub fn MediaMonitor::close(self : MediaMonitor) -> Unit {
  self.socket.close()
}

///|
async fn MediaMonitor::read_message(self : MediaMonitor) -> Json {
  guard self.socket.read_until(b"\n") is Some(line) else {
    fail("QEMU monitor closed")
  }
  @json.parse(@utf8.decode(line))
}

///|
async fn MediaMonitor::query(
  self : MediaMonitor,
  cmd : String,
  arguments? : Json,
) -> Json {
  let req : Json = if arguments is Some(value) {
    { "execute": Json::string(cmd), "arguments": value }
  } else {
    { "execute": Json::string(cmd) }
  }
  self.socket.write(@utf8.encode(req.stringify() + "\n"))
  for ;; {
    match self.read_message() {
      { "return": value, .. } => break value
      { "event": _, .. } => continue
      msg => fail("QEMU monitor rejected \{cmd}: \{msg.stringify()}")
    }
  }
}

///|
/// QEMU owns the ephemeral forwarding socket from allocation through exit.
/// Never release a host reservation and hope QEMU can bind it later.
pub async fn MediaMonitor::forwarded_port(
  self : MediaMonitor,
  guest : Int32,
  backend~ : String = "lan",
) -> String {
  @async.with_timeout(5000, () => {
    guard self.query("human-monitor-command", arguments={
        "command-line": "info usernet",
      })
      is String(table) else {
      fail("missing QEMU forwarding inventory")
    }
    forwarded_port(table, backend, guest)
  })
}

///|
fn forwarded_port(
  table : String,
  backend : String,
  guest : Int32,
) -> String raise {
  let mut selected = false
  let mut found : String? = None
  for raw in table.split("\n") {
    let line = raw.trim()
    if line.has_prefix("Hub ") {
      selected = line.has_suffix("(" + backend + "):")
    } else if selected {
      let fields = line
        .to_owned()
        .replace_all(old="\t", new=" ")
        .split(" ")
        .filter(s => !s.is_empty())
        .to_array()
      if fields is ["TCP[HOST_FORWARD]", _, "127.0.0.1", port, _, target, ..] &&
        target == guest.to_string() {
        let number = @string.parse_int(port)
        guard number is (1..<=65535) && found is None else {
          fail("invalid or ambiguous QEMU forwarded port")
        }
        found = Some(number.to_string())
      }
    }
  }
  guard found is Some(port) else { fail("missing loopback QEMU forward") }
  port
}

///|
/// Accept QEMU on the listener reserved before launch. Keep this session
/// until the guest exits so repeated measurements share one QMP handshake.
pub async fn MediaMonitor::accept(listener : @socket.TcpServer) -> MediaMonitor {
  @async.with_timeout(5000, () => {
    let monitor = { socket: listener.accept(), }
    errdefer monitor.close()
    let hello = monitor.read_message()
    guard hello is { "QMP": _, .. } else {
      fail("Unexpected QMP greeting: " + hello.stringify())
    }
    ignore(monitor.query("qmp_capabilities"))
    monitor
  })
}

///|
pub async fn MediaMonitor::read(
  self : MediaMonitor,
  attached : Bool,
  count? : Int32,
  pause? : Bool,
) -> Int64 {
  @async.with_timeout(5000, () => {
    if pause is Some(stop) {
      ignore(self.query(if stop { "stop" } else { "cont" }))
    }
    guard self.query("query-block") is Array(devices) else {
      fail("missing block inventory")
    }
    assert_eq(devices.length(), count.unwrap_or(if attached { 1 } else { 0 }))
    for dev in devices {
      assert_true(dev is { "inserted": { "ro": true, .. }, .. })
    }
    if !attached {
      assert_eq(self.query("query-named-block-nodes"), [])
    }
    guard self.query("query-blockstats") is Array(stats) else {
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
  for
    i, (start, size) in [
      (2048, 32768),
      (34816, 65536),
      (100352, 196608),
      (128, 128),
    ] {
    f
    .at((450 + 16 * i).to_int64())
    .write(join_bytes([b"\x83\x00\x00\x00", le(start), le(size)]))
  }
  f.at(510L).write(b"\x55\xaa")
  f.at(5120L).write(b"OLRCvirt-a64")
}
