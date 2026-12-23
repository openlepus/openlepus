///|
async fn media_read(port : String, attached : Bool) -> Int64 {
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
    guard query("query-block") is Array(devices) else {
      fail("missing block inventory")
    }
    assert_eq(devices.length(), if attached { 1 } else { 0 })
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
async fn sizes(name : String) -> (Int32, Int32) {
  let data = @lab.load(name + ".efi")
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
async fn probe_firmware(profile : String) -> Unit {
  guard profile is ("rescue" | "direct" | "recovery") else {
    fail("unknown probe target")
  }
  let base = sizes(profile)
  let probe = sizes(profile + "-probe")
  assert_true(probe.0 - base.0 <= 4096 && probe.1 - base.1 <= 4096)
  ignore(sizes(profile + "-metrics"))
  ignore(sizes(profile + "-probe-metrics"))
  @async.with_timeout(240000, () => {
    ignore(exercise(profile, false, false))
    ignore(exercise(profile + "-probe", true, false))
    let control = exercise(profile + "-metrics", false, true)
    let active = exercise(profile + "-probe-metrics", true, true)
    assert_true(active - control <= 256)
  })
}

///|
async fn damaged_disk(path : String) -> Unit {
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
    .write(@lab.join_bytes([b"\x83\x00\x00\x00", le(start), le(size)]))
  }
  f.at(510L).write(b"\x55\xaa")
  f.at(5120L).write(b"OLRCvirt-a64")
}

///|
async fn exercise(name : String, active : Bool, metrics : Bool) -> Int32 {
  let efi = @env.get_env_var("OPENLEPUS_RESCUE_FIRMWARE").unwrap_or(
    @env.get_env_var("OPENLEPUS_EFI").unwrap_or(""),
  )
  guard efi != "" else { fail("set OPENLEPUS_RESCUE_FIRMWARE") }
  let dir = @fs.tmpdir(prefix="service-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  let qmp = @lab.free_port()
  let port = @lab.free_port()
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
    "-no-user-config",
    "-display",
    "none",
    "-serial",
    "stdio",
    "-monitor",
    "none",
    "-no-reboot",
    "-bios",
    efi,
    "-kernel",
    @lab.artifact(name + ".efi"),
    "-device",
    "virtio-rng-device",
    "-qmp",
    "tcp:127.0.0.1:" + qmp + ",server=on,wait=off",
    ..nic("lan", port, "03:01"),
  ]
  if metrics {
    damaged_disk(dir + "/disk")
    args.append([
      "-drive",
      "if=none,id=bad,file=" + dir + "/disk,format=raw,readonly=on",
      "-device",
      "virtio-blk-device,drive=bad",
    ])
  }
  let mut peak = 0
  @async.with_task_group(group => {
    let samples : Array[String] = []
    let server = @lab.console(group, args, on_line=line => {
      if line.contains("RESCUE_METRICS ") {
        samples.push(line)
      }
    })
    defer @async.protect_from_cancel(() => server.machine.stop())
    ignore(server.until("SNP initialized", timeout=30000))
    ignore(server.until("SNP + lwIP listening 10.0.2.15:80", timeout=30000))
    let read = media_read(qmp, metrics)
    assert_true(read < 1048576L && (read > 0L) == metrics)
    probe_client(
      group,
      port,
      if active {
        "rescue"
      } else {
        "control"
      },
      media=if metrics { "damaged" } else { "missing" },
    )
    ignore(media_read(qmp, metrics))
    if !metrics {
      assert_true(samples.is_empty())
      return
    }
    let n = samples.length()
    assert_true(n > 1)
    @async.with_timeout(6000, () => {
      while samples.length() == n {
        @async.sleep(100)
      }
    })
    let first = counters(samples[0])
    let last = counters(samples.last().unwrap())
    assert_eq(first["ms"] + first["requests"] + first["timers"], 0)
    assert_true(last["ms"] >= 10000)
    assert_eq(last["errors"] + last["alloc_errors"], 0)
    for key in ["udp_peak", "udp_used"] {
      assert_eq(last[key], if active { 1 } else { 0 })
    }
    assert_eq(last["requests"], if active { 28 } else { 0 })
    assert_eq(last["timers"], last["requests"])
    assert_eq(last["heap_live"], first["heap_live"])
    for key in ["heap_peak", "lwip_peak", "tcp_peak"] {
      assert_true(
        last[key] > 0 &&
        last[key] <= (if key == "tcp_peak" { 24 } else { 65536 }),
      )
    }
    peak = last["heap_peak"]
  })
  peak
}
