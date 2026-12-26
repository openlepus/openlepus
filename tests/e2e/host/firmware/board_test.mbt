///|
struct Board {
  group : @async.TaskGroup
  dir : String
  disk : String
  guests : Map[String, @lab.Console]
  trace : BootTrace
  port : String
  rescue : String
  wan : String
  mut changing : Bool
  mut lease : String
}

///|
// Record fixed markers only. The serial stream also carries device identity
// and setup credentials. Keep observing after a reset on the same console.
let boot_markers : ReadOnlyArray[String] = [
  "UEFI firmware", "BdsDxe:", "OpenLepus EFI: selecting boot slot", "selected slot A",
  "selected slot B", "selected slot R", "checking slot A", "checking slot B", "kernel read",
  "kernel verified", "archive verified", "start slot A", "start slot B", "Linux EFI stub",
  "OpenLepus EFI: failure", "OpenLepus EFI: failed slot", "OpenLepus EFI: Web Rescue",
  "EFI stub: Booting Linux", "Linux version", "Waiting for root device", "VFS: Cannot open root device",
  "VFS: Mounted root", "SQUASHFS error", "Kernel panic", "Run /init", "init: fatal",
  "init: ready pid=1", "init: spawn failed", "startup owner", "startup settings",
  "startup ports", "routing ready", "init: reboot", "reboot: Restarting system",
]

///|
struct BootTrace {
  start : Int64
  mut lines : Int32
  mut last_ms : Int64
  events : Array[String]
}

///|
fn BootTrace::observe(self : BootTrace, line : String, now : Int64) -> Unit {
  self.lines += 1
  self.last_ms = now - self.start
  for marker in boot_markers {
    if line.contains(marker) {
      if self.events.length() == 24 {
        ignore(self.events.remove(0))
      }
      self.events.push("\{self.last_ms}ms \{marker}")
      break
    }
  }
}

///|
/// One extra private disk may wait for a real timeout alongside the main cases.
let timeout_gate : @async.Mutex = @async.Mutex()

///|
#callsite(autofill(loc))
async fn board(
  loc~ : SourceLoc,
  action : async (Board) -> Unit,
  blank~ : Bool = false,
  lane~ : @async.Mutex = gate,
) -> Unit {
  lane.acquire()
  defer lane.release()
  let finish = @lab.timer("installed", loc~)
  defer finish()
  guard env("EFI") != "" && env("SERVICES") is ("" | "combined") else {
    fail("Set OPENLEPUS_EFI and use the installed service profile")
  }
  let dir = @fs.tmpdir(prefix="openlepus-efi-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  let disk = dir + "/state.img"
  if blank {
    ignore(run("truncate", ["-s", "145M", disk]))
  } else {
    ignore(run("cp", ["--sparse=always", image("factory.img"), disk]))
  }
  @async.with_timeout(660000, () => {
    @async.with_task_group(group => {
      let b : Board = {
        group,
        dir,
        disk,
        guests: {},
        trace: { start: @async.now(), lines: 0, last_ms: 0, events: [], },
        port: @lab.free_port(),
        rescue: @lab.free_port(),
        wan: @lab.free_port(),
        changing: false,
        lease: "",
      }
      defer @async.protect_from_cancel(() => {
        for _, vm in b.guests {
          vm.machine.stop()
        }
      })
      errdefer {
        let t = b.trace
        let stages = t.events.join(" -> ")
        println(
          "EFI router \{loc} elapsed=\{@async.now() - t.start}ms lines=\{t.lines} last=\{t.last_ms}ms stages=[\{stages}]",
        )
      }
      action(b)
    })
  })
}

///|
async fn Board::boot(
  self : Board,
  role : String,
  third~ : Bool = false,
  fault? : Int32,
  on_chunk? : (String) -> Unit,
  switch_port? : String,
) -> @lab.Console {
  let router = role == "router"
  let args = [
    "-machine",
    if router {
      "virt,accel=tcg,acpi=off"
    } else {
      "virt,accel=tcg"
    },
    "-cpu",
    "cortex-a57",
    "-m",
    if router {
      "512M"
    } else {
      "256M"
    },
    "-nodefaults",
    "-no-user-config",
    "-display",
    "none",
    "-monitor",
    "none",
    "-serial",
    "stdio",
    "-device",
    "virtio-rng-device",
  ]
  if router {
    let cpus = @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
    guard cpus is ("1" | "2" | "3" | "4") else { fail("invalid CPU count") }
    args.append(["-smp", cpus, "-bios", env("EFI")])
    if direct {
      args.append(["-kernel", env("DIRECT_EFI")])
    }
  } else {
    let verify = if production && role == "client" {
      " OPENLEPUS_ORIGIN=verify"
    } else {
      ""
    }
    args.append(
      [
        "-kernel",
        @lab.artifact("kernel/out/arch/arm64/boot/Image"),
        ..@lab.root_disk(@lab.artifact("lab.sqfs")),
        "-append",
        "console=ttyAMA0 earlycon=pl011,0x09000000 " +
        @lab.root_args +
        " OPENLEPUS_STATION=verify OPENLEPUS_ROLE=" +
        role +
        verify,
      ],
    )
  }
  if fault is None {
    for (name, mac) in [("wan", "01"), ("lan", "02"), ("spare", "03")] {
      if name == "spare" && !(third && router) {
        continue
      }
      if (name == "wan" && role == "client") ||
        (name == "lan" && role == "upstream") {
        continue
      }
      let path = if name == "lan" && switch_port is Some(port) {
        "inet,addr.host=127.0.0.1,addr.port=" + port
      } else if name == "wan" && third {
        "inet,addr.host=127.0.0.1,addr.port=" + self.wan
      } else {
        "unix,addr.path=" + self.dir + "/" + name
      }
      args.append([
        "-netdev",
        "stream,id=" +
        name +
        ",server=" +
        (if router { "on" } else { "off" }) +
        ",addr.type=" +
        path,
        "-device",
        "virtio-net-device,netdev=" +
        name +
        ",mac=52:54:00:00:" +
        mac +
        (if router { ":01" } else { ":02" }),
      ])
    }
  }
  if (router && install && !third) || role == "client" {
    let (name, forward) = if router {
      ("rescue", self.rescue + "-10.0.2.15:80")
    } else {
      ("host", self.port + "-10.0.2.15:443")
    }
    args.append([
      "-netdev",
      "user,id=" + name + ",restrict=on,hostfwd=tcp:127.0.0.1:" + forward,
      "-device",
      "virtio-net-device,netdev=" + name + ",mac=52:54:00:00:03:01",
    ])
  }
  if router {
    let file = match fault {
      None => "file=" + self.disk
      Some(sector) =>
        "file.driver=blkdebug,file.image.driver=file,file.image.filename=" +
        self.disk +
        ",file.inject-error.0.event=write_aio,file.inject-error.0.iotype=write,file.inject-error.0.errno=5,file.inject-error.0.once=on,file.inject-error.0.sector=" +
        sector.to_string()
    }
    args.append([
      "-drive",
      file + ",format=raw,if=none,id=state",
      "-device",
      "virtio-blk-device,drive=state",
    ])
  }
  let vm = @lab.console(self.group, args, on_chunk?, on_line=line => {
    if router {
      self.trace.observe(line, @async.now())
    }
    if line.contains("Rescue upload") ||
      line.contains("Rescue peak") ||
      line.contains("update: verified") {
      println(line)
    }
    if role == "client" {
      if line.has_prefix("lease discovery") {
        self.changing = true
      }
      if line.has_prefix("lease=") {
        self.changing = line != self.lease
        self.lease = line
      }
      if line == "relay ready" {
        self.changing = false
      }
    }
  })
  self.guests[role] = vm
  vm
}

///|
fn selected(slot : String, trial : Int32) -> String {
  if direct {
    "OpenLepus EFI: start slot " + slot + " trial=" + trial.to_string()
  } else {
    "OpenLepus EFI: selected slot " + slot
  }
}

///|
let banner = "OpenLepus EFI: Web Rescue"

///|
async test "installed production UART remains log-only" {
  if enabled(production, "production image") {
    board(b => {
      let router = b.boot("router")
      ignore(router.until("routing ready"))
      for command in ["OPENLEPUS_UART_INPUT_SENTINEL", "root", "status"] {
        router.send(command)
      }
      @async.sleep(3000)
      while router.lines.try_get() is Some(line) {
        for
          marker in [
            "OPENLEPUS_UART_INPUT_SENTINEL", "login:", "Password:", "lepus>", "/ #",
            "~ #",
          ] {
          assert_false(line.contains(marker))
        }
      }
    })
  }
}

///|
async fn fault(kind : String) -> Unit {
  if !enabled(direct && !install, "installed Direct EFI for " + kind) {
    return
  }
  board(b => {
    let disk = b.disk
    patch(disk, 4608, b"BOK!")
    match kind {
      "large" => ignore(run("truncate", ["-s", "1T", disk]))
      "partition" => patch(disk, 450, b"\xef")
      "marker" => patch(disk, 5120, b"MNR2")
      "selector" => patch(disk, 4096, b"XOK!")
      "both slots" => {
        patch(disk, slot_b, @fs.read_binary(image("test-2.olst"))[256:])
        for offset in [slot_a, slot_b] {
          patch(disk, offset + 512, b"bad")
        }
      }
      _ => fail("unknown disk fault")
    }
    let before = region(disk, 0, 5632)
    let router = b.boot("router")
    if kind == "both slots" {
      ignore(router.until("failed slot B"))
      ignore(router.until("failed slot A"))
    }
    ignore(router.until(banner))
    ignore(router.until("lwIP listening"))
    let after = region(disk, 0, 5632)
    if kind == "both slots" {
      assert_true(
        before[:4608] == after[:4608] &&
        after[4608:5120] == Bytes::make(512, 0)[:] &&
        before[5120:] == after[5120:],
      )
    } else {
      assert_true(before == after)
    }
  })
}

///|
async test "Direct EFI Rescue after large" {
  fault("large")
}

///|
async test "Direct EFI Rescue after partition" {
  fault("partition")
}

///|
async test "Direct EFI Rescue after marker" {
  fault("marker")
}

///|
async test "Direct EFI Rescue after selector" {
  fault("selector")
}

///|
async test "Direct EFI Rescue after both slots" {
  fault("both slots")
}

///|
async test "Direct EFI preserves an unmountable data partition" {
  if enabled(direct && recovery, "Direct EFI recovery") {
    board(b => {
      patch(b.disk, mib + 1024, Bytes::make(1024, 0))
      let before = region(b.disk, mib, 16 * mib)
      let router = b.boot("router")
      ignore(router.until("routing ready"))
      ignore(router.until("persistent data unavailable"))
      router.machine.stop()
      assert_true(before == region(b.disk, mib, 16 * mib))
    })
  }
}
