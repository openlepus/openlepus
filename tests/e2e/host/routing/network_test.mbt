///|
struct Network {
  group : @async.TaskGroup
  dir : String
  scenario : String
  mut port : String
  mut monitor : @socket.Tcp?
  guests : Map[String, @lab.Console]
  trace : Array[String]
}

///|
async fn Network::start(self : Network, role : String) -> @lab.Console {
  let finish = @lab.timer("start/" + role)
  defer finish()
  let router = role == "router"
  let wired = self.scenario is ("offline" | "read-only")
  let wan = self.scenario == "wan"
  let dual = @lab.profile() is ("native" | "dns")
  let mut cmd = "OPENLEPUS_ROLE=" + role
  if router && wired {
    cmd += " mac80211_hwsim.radios=0 OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0"
  } else {
    cmd += " OPENLEPUS_STATION=verify"
    if router {
      if @env.get_env_var("OPENLEPUS_TEST_MODE") == Some("quick") {
        cmd += " OPENLEPUS_TRIAL=quick"
      }
      match self.scenario {
        "absent" | "wan" => cmd += " mac80211_hwsim.radios=0"
        "unknown" => cmd += " mac80211_hwsim.radios=1"
        _ => ()
      }
    } else if wan || wired {
      cmd += " OPENLEPUS_UPLINK=verify"
      if dual {
        cmd += if role == "upstream" {
          " OPENLEPUS_WAN_ALTERNATE=verify"
        } else {
          " OPENLEPUS_DNS_PROBE=verify"
        }
      }
    }
  }
  let args = if router {
    @lab.router_guest(self.dir, cmd, admin=!wired)
  } else {
    @lab.qemu(@lab.artifact("lab.sqfs"), cmd)
  }
  let control = router &&
    (wan || (self.scenario == "interrupted" && @lab.profile() == "native"))
  // Have QEMU connect to the test. No guest monitor listens on the host.
  let forwards = role == "client" || (router && wired)
  let listener = if control || forwards {
    Some(@socket.TcpServer(@socket.Addr::parse("127.0.0.1:0")))
  } else {
    None
  }
  defer (if listener is Some(server) { server.close() })
  if listener is Some(server) {
    args.append([
      "-qmp",
      "tcp:127.0.0.1:" + server.local_addr().port.to_string(),
    ])
  }
  if router {
    let cpus = match self.scenario {
      "absent" => "1"
      "unknown" => "2"
      _ => @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
    }
    guard cpus is ("1" | "2" | "3" | "4") else { fail("invalid CPU count") }
    args.append(["-smp", cpus])
    @lab.state_disk(args, self.dir, ro=self.scenario == "read-only")
  }
  let endpoint = (if router { "server=on" } else { "server=off" }) +
    ",addr.type=unix,addr.path=" +
    self.dir +
    "/"
  if role != "client" {
    @lab.link(
      args,
      "wan",
      (if wired { "11" } else { "01" }) + (if router { ":01" } else { ":02" }),
      endpoint + "wan",
      control~,
    )
  }
  if !wired && role != "upstream" {
    @lab.link(
      args,
      "lan",
      if router {
        "02:01"
      } else {
        "02:02"
      },
      endpoint + "lan",
    )
  }
  if forwards {
    let (name, net, target, mac) = if wired {
      ("lan", ",net=10.42.0.0/24", "10.42.0.1", "12:01")
    } else {
      ("host", "", "10.0.2.15", "03:01")
    }
    args.append([
      "-netdev",
      "user,id=" +
      name +
      ",restrict=on" +
      net +
      ",hostfwd=tcp:127.0.0.1:0-" +
      target +
      ":443",
      "-device",
      "virtio-net-device,netdev=" + name + ",mac=52:54:00:00:" + mac,
    ])
  }
  let debug = @env.get_env_var("OPENLEPUS_TEST_LOG") == Some("debug")
  let console = @lab.console(self.group, args, on_line=line => {
    if (
        router &&
        (
          line.has_prefix("init: started pid=") ||
          line.has_prefix("init: reaped pid=") ||
          line.has_prefix("init: ready pid=") ||
          line.has_prefix("routing ready ") ||
          line == "AP enabled" ||
          line == "station launcher or control endpoint failed" ||
          line == "station association not verified" ||
          line == "station associated" ||
          line == "station DHCP ready" ||
          line == "OpenLepus Router  manager ready"
        )
      ) ||
      (
        role == "client" &&
        (
          line.has_prefix("lease=") ||
          line == "lease discovery" ||
          line == "relay ready" ||
          line == "relay retained"
        )
      ) {
      if self.trace.length() == 64 {
        ignore(self.trace.remove(0))
      }
      let event = role + " " + @env.now().to_string() + " " + line
      self.trace.push(event)
      if debug {
        println("routing timeline " + event)
      }
    }
  })
  self.guests[role] = console
  if listener is Some(server) {
    if forwards {
      // The lease client and wired router each own their own HTTPS forward.
      // Let QEMU bind it before publishing the port to the browser.
      let monitor = @lab.MediaMonitor::accept(server)
      defer monitor.close()
      self.port = monitor.forwarded_port(
        443,
        backend=if wired { "lan" } else { "host" },
      )
    } else {
      @async.with_timeout(10000, () => {
        let socket = server.accept()
        self.monitor = Some(socket)
        guard socket.read_until(b"\n") is Some(hello) &&
          @utf8.decode(hello).contains("QMP") else {
          fail("missing QMP greeting")
        }
        qmp(socket, { "execute": "qmp_capabilities" })
      })
    }
  }
  console
}

///|
async fn Network::carrier(self : Network, up : Bool) -> Unit {
  @async.with_timeout(5000, () => {
    guard self.monitor is Some(socket) else { fail("missing QMP connection") }
    qmp(socket, {
      "execute": "set_link",
      "arguments": { "name": "port-wan", "up": if up { true } else { false } },
    })
  })
  let router = self.guests.get("router").unwrap()
  router.send("wan-carrier")
  ignore(router.until("^init: wan-carrier$"))
  ignore(
    router.until(
      if up {
        "^owner: wan carrier=1$"
      } else {
        "^owner: wan carrier=0$"
      },
    ),
  )
}

///|
async fn qmp(socket : @socket.Tcp, req : Json) -> Unit {
  socket.write(@utf8.encode(req.stringify() + "\n"))
  for ;; {
    guard socket.read_until(b"\n") is Some(line) else { fail("QMP EOF") }
    match @json.parse(@utf8.decode(line)) {
      { "return": _, .. } => break
      { "event": _, .. } => continue
      _ => fail("QMP rejected command")
    }
  }
}

///|
async fn Network::prepare(self : Network) -> Unit {
  let router = self.start("router")
  if self.scenario is ("offline" | "read-only") {
    let events = [
      "routing ready wan=eth1 lan=eth0", "OpenLepus Router  manager ready",
    ]
    if self.scenario == "offline" {
      events.push("trial windows wired=30")
    }
    return router.milestones(events)
  }
  ignore(router.until("routing ready"))
  let inventory = self.scenario is ("absent" | "unknown")
  if !inventory && self.scenario != "wan" {
    let windows = router.until("^trial windows wired=")
    assert_eq(
      windows,
      if @env.get_env_var("OPENLEPUS_TEST_MODE") == Some("quick") {
        "trial windows wired=15 wireless=6"
      } else {
        "trial windows wired=30 wireless=30"
      },
    )
  }
  if !inventory {
    ignore(self.start("upstream"))
  }
  let client = self.start("client")
  if self.scenario == "wan" {
    ignore(
      self.guests.get("upstream").unwrap().until("^uplink ready 192.0.2.1$"),
    )
  }
  ignore(client.lease())
  ignore(client.until("^relay ready$"))
}

///|
async fn Network::check_https(self : Network, first : Bool) -> String {
  let wired = self.scenario is ("offline" | "read-only")
  let ca = @lab.artifact(
    if wired {
      "wired/server.crt"
    } else {
      "admin/server.crt"
    },
  )
  @lab.check_https(self.dir, self.port, ca, first)
}

///|
async fn Network::dispatch(self : Network, body : String) -> String {
  let fields = body.split("\n").map(s => s.to_owned()).to_array()
  match fields {
    ["upstream"] if self.scenario == "offline" &&
      !self.guests.contains("upstream") => {
      ignore(self.start("upstream"))
      ""
    }
    ["https"] => self.check_https(false)
    ["first"] => self.check_https(true)
    ["carrier", value] => {
      self.carrier(value == "true")
      ""
    }
    [role, op, .. rest] => {
      guard self.guests.get(role) is Some(vm) else { fail("unknown guest") }
      vm.dispatch(op, rest)
    }
    _ => fail("invalid lab request")
  }
}
