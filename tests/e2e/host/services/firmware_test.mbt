///|
async fn probe_firmware(profile : String) -> Unit {
  guard profile is ("rescue" | "direct" | "recovery") else {
    fail("unknown probe target")
  }
  let base = @lab.sizes(profile)
  let probe = @lab.sizes(profile + "-probe")
  let file_growth = probe.0 - base.0
  let image_growth = probe.1 - base.1
  assert_true(
    file_growth <= 4096 && image_growth <= 4096,
    msg="\{profile} probe grew the file by \{file_growth} bytes and the loaded image by \{image_growth} bytes (limit 4096 each)",
  )
  ignore(@lab.sizes(profile + "-metrics"))
  ignore(@lab.sizes(profile + "-probe-metrics"))
  @async.with_timeout(240000, () => {
    ignore(exercise(profile, false, false))
    ignore(exercise(profile + "-probe", true, false))
    let control = exercise(profile + "-metrics", false, true)
    let active = exercise(profile + "-probe-metrics", true, true)
    assert_true(active - control <= 256)
  })
}

///|
async fn exercise(name : String, active : Bool, metrics : Bool) -> Int32 {
  let efi = @env.get_env_var("OPENLEPUS_RESCUE_FIRMWARE").unwrap_or(
    @env.get_env_var("OPENLEPUS_EFI").unwrap_or(""),
  )
  guard efi != "" else { fail("set OPENLEPUS_RESCUE_FIRMWARE") }
  let dir = @fs.tmpdir(prefix="service-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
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
    "tcp:127.0.0.1:" + listener.local_addr().port.to_string(),
    ..nic("lan", port, "03:01"),
  ]
  if metrics {
    @lab.damaged_disk(dir + "/disk")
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
    let qmp = @lab.MediaMonitor::accept(listener)
    defer qmp.close()
    ignore(server.until("SNP initialized", timeout=30000))
    ignore(server.until("SNP + lwIP listening 10.0.2.15:80", timeout=30000))
    let read = qmp.read(metrics)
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
    ignore(qmp.read(metrics))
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
