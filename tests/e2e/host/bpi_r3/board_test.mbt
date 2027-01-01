///|
#callsite(autofill(loc))
async fn card(
  loc~ : SourceLoc,
  target : String,
  action : async (String) -> Unit,
  deadline~ : Int32 = 180000,
) -> Unit {
  let release = @lab.reserve(Exclusive, loc~)
  defer release()
  let finish = @lab.timer("card", loc~)
  defer finish()
  let dir = @fs.tmpdir(prefix="openlepus-r3-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @async.with_timeout(deadline, () => {
    let name = if target == "" { "disk" } else { target + "-disk" }
    ignore(
      run("cp", [
        "--sparse=always",
        "--reflink=auto",
        @lab.artifact("bpi-r3/" + name + "/sd.img"),
        dir + "/sd.img",
      ]),
    )
    action(dir)
  })
}

///|
async fn board(
  action : async (Board) -> Unit,
  fixture~ : String = "",
  web~ : Bool = false,
  deadline~ : Int32 = 180000,
  upstream~ : Bool = false,
  target~ : String = "hardware-native-shell",
) -> Unit {
  card(
    target,
    dir => {
      if fixture != "" {
        overlay(dir, fixture)
      }
      boot(dir, action, fixture~, web~, upstream~)
    },
    deadline~,
  )
}

///|
priv enum BoardPort {
  Stream(String)
  Forward(@socket.TcpServer, Int32)
}

///|
#callsite(autofill(loc))
async fn boot(
  loc~ : SourceLoc,
  dir : String,
  action : async (Board) -> Unit,
  fixture~ : String = "",
  web~ : Bool = false,
  upstream~ : Bool = false,
  rescue~ : Bool = false,
  manual~ : Bool = false,
  standalone~ : Bool = false,
  reboot~ : Bool = false,
  lan_listener? : @socket.TcpServer,
  spare~ : Bool = false,
  qmp~ : String = "",
) -> Unit {
  expand_card(dir)
  let (lan, binding) : (String, BoardPort) = if web && lan_listener is None {
    guard qmp == "" else { fail("Web forwarding needs its own monitor") }
    let (net, address, target) = if rescue {
      ("10.0.2.0/24", "10.0.2.15", 80)
    } else {
      ("10.42.0.0/24", "10.42.0.1", 443)
    }
    // QEMU keeps the loopback socket from bind through the last browser request.
    (
      "user,id=lan,restrict=on,net=\{net},hostfwd=tcp:127.0.0.1:0-\{address}:\{target}",
      Forward(@socket.TcpServer(@socket.Addr::parse("127.0.0.1:0")), target),
    )
  } else {
    let (server, port) = match lan_listener {
      Some(listener) => ("off", listener.local_addr().port.to_string())
      None => ("on", @lab.free_port())
    }
    (
      "stream,id=lan,server=\{server},addr.type=inet,addr.host=127.0.0.1,addr.port=\{port}",
      Stream(port),
    )
  }
  defer (if binding is Forward(listener, _) { listener.close() })
  @lab.observed(loc~, group => {
    let args = [
      "-machine",
      "mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=" +
      (if upstream { "wan" } else { "-" }) +
      (if spare { ":lan:lan1:lan2:lan3" } else { ":lan:-:-:-" }),
      "-m",
      "2048",
      "-smp",
      "4",
      ..if reboot || qmp != "" {
        []
      } else {
        ["-no-reboot"]
      },
      "-nodefaults",
      "-no-user-config",
      "-display",
      "none",
      "-serial",
      "stdio",
      "-monitor",
      "none",
      "-nic",
      "none",
      "-drive",
      "if=sd,format=raw,file=" + dir + "/sd.img",
      "-netdev",
      lan,
    ]
    if binding is Forward(listener, _) {
      args.append([
        "-qmp",
        "tcp:127.0.0.1:" + listener.local_addr().port.to_string(),
      ])
    } else if qmp != "" {
      args.append([
        "-d",
        "guest_errors",
        "-qmp",
        "tcp:127.0.0.1:" + qmp + ",server=on,wait=off",
      ])
    }
    let wan = @lab.free_port()
    if upstream {
      args.append([
        "-netdev",
        "stream,id=wan,server=on,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
        wan,
      ])
    }
    let ports : Array[String] = []
    if spare {
      for i in 1..<4 {
        let p = @lab.free_port()
        ports.push(p)
        args.append([
          "-netdev",
          "stream,id=lan\{i},server=on,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
          p,
        ])
      }
    }
    let machine = @lab.launch(
      group,
      @lab.artifact("bpi-r3/qemu/qemu-system-aarch64"),
      @lab.capture_network(group, args),
      stderr=Collect,
    )
    let log = capture(note=@lab.observer(group, role="board"))
    defer @async.protect_from_cancel(() => {
      machine.stop()
      machine.child.stderr.close()
      log.save()
    })
    for
      (stream, err) in [
        (machine.child.stdout, false),
        (machine.child.stderr, true),
      ] {
      group.spawn_bg(no_wait=true, () => {
        while stream.text.read() is Some(chunk) {
          log.feed(chunk, err~)
        }
        log.closed += 1
        log.changed.put(true)
      })
    }
    let port = match binding {
      Stream(port) => port
      Forward(listener, target) => {
        let monitor = @lab.MediaMonitor::accept(listener)
        defer monitor.close()
        monitor.forwarded_port(target)
      }
    }
    let b : Board = { machine, log, port, group, wan, dir, extra_lan: ports, }
    ignore(b.expect(["BROM: SD boot"], err=true))
    ignore(
      b.expect([
        "BL2: ", "mt7986-sdmmc-ddr4", "Detected DRAM size: 2048MB", "BL31: v", "Model: BananaPi BPi-R3",
      ]),
    )
    if manual {
      ignore(b.expect(["Web Rescue (read only)"], timeout=30000))
      b.send("\u001b[B")
      ignore(b.expect(["OpenLepus: manual SD Rescue"], timeout=10000))
    }
    ignore(b.expect(["mmc0 is current device"]))
    if rescue {
      if !manual {
        ignore(b.expect(["OpenLepus: automatic SD Rescue"]))
      }
      if standalone {
        ignore(
          b.expect([
            "## Starting application at 0x60000000", "Web Rescue  /  U-Boot", "OpenLepus Rescue: U-Boot + lwIP listening 10.0.2.15:80",
          ]),
        )
      } else {
        ignore(
          b.expect([
            "OpenLepus EFI: Web Rescue", "Web Rescue  /  UEFI", "OpenLepus Rescue: SNP + lwIP listening 10.0.2.15:80",
          ]),
        )
      }
    } else {
      ignore(
        b.expect(if qmp == "" { linux } else { [..linux, watchdog_ready] }),
      )
      let ready = [
        "BPI-R3 microSD state and switch ports ready", "routing ready wan=wan lan=br-lan",
      ]
      if fixture is ("native-manager-fault" | "native-shell-fault") {
        ready.push("FAULT-INJECT ARMED")
      }
      ignore(b.expect(ready))
    }
    action(b)
    b.healthy()
  })
}

///|
async fn Board::web(self : Board, identity~ : String = profile) -> Unit {
  for _ in 0..<8 {
    let result = @process.run(
      "curl",
      [
        "-q",
        "--noproxy",
        "*",
        "-s",
        "--cacert",
        @lab.artifact(identity + "/server.crt"),
        "--max-time",
        "2",
        "-o",
        "/dev/null",
        "-w",
        "%{http_code}",
        "https://127.0.0.1:" + self.port + "/api/v1/system",
      ],
      stdout=Collect,
    )
    if result.stdout_text() == "200" {
      return
    }
    @async.sleep(250)
  }
  fail("Web API did not recover")
}

///|
async fn Board::enter(self : Board) -> Unit {
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      for ;; {
        self.send("")
        @async.sleep(500)
      }
    })
    let output = self.expect(["lepus> "], timeout=15000)
    assert_false(output.contains("login: ") || output.contains("Password: "))
  })
}

///|
async fn Board::command(
  self : Board,
  cmd : String,
  marker : String,
  timeout~ : Int32 = 10000,
) -> String {
  self.send(cmd)
  let result = self.expect([marker], timeout~)
  result + self.expect(["\n\r\u001b[Klepus> "], timeout~)
}

///|
async fn Board::child_pid(self : Board, marker : String) -> String {
  ignore(self.expect([marker], timeout=15000))
  let line = self.expect(["\n"], timeout=15000)
  guard pid(line, "") is Some(id) else { fail("missing child PID") }
  id
}

///|
async fn expand_card(dir : String) -> Unit {
  let path = dir + "/sd.img"
  // QEMU SD requires a power of two. Only expand private guest copies.
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  if file.size() == 256L * 1048576L {
    return
  }
  assert_eq(file.size(), 240L * 1048576L)
  ignore(run("truncate", ["-s", "256M", path]))
  ignore(run("sgdisk", ["-e", path]))
}
