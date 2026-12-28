///|
priv struct RescueGuest {
  port : String
  qmp : @lab.MediaMonitor
  samples : Array[Map[String, Int64]]
  dns : Bool
  group : @async.TaskGroup
}

///|
async fn RescueGuest::connect(self : RescueGuest) -> @network.Link {
  @network.Link::new(
    @socket.Tcp::connect(@socket.Addr::parse("127.0.0.1:" + self.port)),
    b"\x52\x54\x00\x00\x03\x01",
    timeout=2000,
    scope=Rescue(dns=self.dns),
  )
}

///|
async fn RescueGuest::peer(
  self : RescueGuest,
  mode : String,
  probe~ : Bool = false,
) -> @lab.Console {
  // Keep one ephemeral port per possible UART request in the isolated
  // static guest. Rapid reloads expose reuse against firmware TIME_WAIT.
  let ports = if mode == "static" {
    " sysctl.net.ipv4.ip_local_port_range=\"40000 40031\""
  } else {
    ""
  }
  let args = @lab.qemu(
    @lab.artifact("lab.sqfs"),
    "OPENLEPUS_STATION=verify OPENLEPUS_ROLE=rescue-client\{ports} mac80211_hwsim.radios=0 OPENLEPUS_RESCUE_CLIENT=" +
    mode +
    (if probe { " OPENLEPUS_DNS_PROBE=verify" } else { "" }),
  )
  @lab.link(
    args,
    "lan",
    "03:02",
    "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" + self.port,
  )
  @lab.console(self.group, args)
}

///|
async fn RescueGuest::runtime(self : RescueGuest) -> Map[String, Int64] {
  let count = self.samples.length()
  assert_true(count > 0)
  @async.with_timeout(5000, () => {
    while self.samples.length() == count ||
          (self.dns && self.samples.last().unwrap()["dns_active"] != 0L) {
      @async.sleep(100)
    }
  })
  let end = self.samples.last().unwrap()
  assert_true(end["ms"] > self.samples[count - 1]["ms"])
  assert_eq(end["errors"] + end["alloc_errors"], 0L)
  for name in ["heap_peak", "lwip_peak"] {
    assert_true(end[name] > 0L && end[name] <= 65536L)
  }
  assert_true(end["tcp_peak"] <= 24L)
  assert_eq(end["udp_peak"], if self.dns { 1L } else { 0L })
  if self.dns {
    assert_eq(end["udp_used"], 1L)
    assert_true(end["dns_udp"] > 0L && end["tcp_peak"] > 0L)
  }
  end
}

///|
fn counters(line : String) -> Map[String, Int64] {
  let row : Map[String, Int64] = Map([])
  for item in line.split(" ") {
    if item.split_once("=") is Some((k, v)) &&
      (Some(@string.parse_int64(v)) catch { _ => None }) is Some(n) {
      row[k.to_owned()] = n
    }
  }
  row
}

///|
async fn rescue_guest(
  group : @async.TaskGroup,
  dir : String,
  name : String,
  medium : String,
  run : async (RescueGuest) -> Unit,
) -> Unit {
  let efi = @env.get_env_var("OPENLEPUS_RESCUE_FIRMWARE").unwrap_or(
    @env.get_env_var("OPENLEPUS_EFI").unwrap_or(""),
  )
  guard efi != "" else { fail("set OPENLEPUS_RESCUE_FIRMWARE") }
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
  ]
  @lab.link(
    args,
    "lan",
    "03:01",
    "server=on,addr.type=inet,addr.host=127.0.0.1,addr.port=" + port,
  )
  if medium != "" {
    let disk = dir + (if medium == "state" { "/state.img" } else { "/disk" })
    let throttle = match medium {
      "damaged" => {
        @lab.damaged_disk(disk)
        ""
      }
      "state" => ""
      "blank" => {
        ignore(
          @process.run("truncate", ["-s", "145M", disk], accepted_exit_code=c => {
            c == 0
          }),
        )
        ",throttling.bps-read=33554432"
      }
      _ => fail("unknown media")
    }
    args.append([
      "-drive",
      "if=none,id=bad,file=" + disk + ",format=raw,readonly=on" + throttle,
      "-device",
      "virtio-blk-device,drive=bad",
    ])
  }
  let samples : Array[Map[String, Int64]] = []
  let mut first_host : Int64? = None
  let mut last_host = 0L
  defer (if first_host is Some(start) && samples.length() > 1 {
    guard samples.last().unwrap().get("ms") is Some(last) &&
      samples[0].get("ms") is Some(first) else {
      ()
    }
    let guest_ms = last - first
    println("e2e clocks host_ms=\{last_host - start} firmware_ms=\{guest_ms}")
  })
  let server = @lab.console(group, args, on_line=line => {
    if line.contains("RESCUE_METRICS ") {
      samples.push(counters(line))
      last_host = @async.now()
      if first_host is None {
        first_host = Some(last_host)
      }
    }
  })
  defer @async.protect_from_cancel(() => server.machine.stop())
  let qmp = @lab.MediaMonitor::accept(listener)
  defer qmp.close()
  let guest : RescueGuest = {
    group,
    port,
    qmp,
    dns: name.contains("-dns"),
    samples,
  }
  ignore(server.until("SNP initialized", timeout=30000))
  let service_port = if name.contains("-tls") { "443" } else { "80" }
  ignore(
    server.until(
      "SNP + lwIP listening 10.0.2.15:" + service_port,
      timeout=30000,
    ),
  )
  let n = guest.qmp.read(medium != "")
  assert_true(n < 1048576L && (n > 0L) == (medium != ""))
  run(guest)
  let total = guest.qmp.read(medium != "")
  if medium == "blank" {
    assert_true(total >= 152043520L)
  }
}
