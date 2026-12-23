///|
struct Console {
  machine : @lab.Machine
  lines : @aqueue.Queue[String]
}

///|
async fn free_port() -> String {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  listener.local_addr().port.to_string()
}

///|
async fn Console::send(self : Console, command : String) -> Unit {
  guard !command.contains("\n") else { fail("invalid console command") }
  self.machine.child.stdin.write(@utf8.encode(command + "\n"))
}

///|
/// Anchors match literal serial lines, prefixes or suffixes. Never interpret
/// the guest output or the caller's text as a regular expression.
async fn Console::until(
  self : Console,
  pattern : String,
  timeout~ : Int32 = 50000,
) -> String {
  let prefix = pattern.has_prefix("^")
  let suffix = pattern.has_suffix("$")
  let start = if prefix { 1 } else { 0 }
  let end = pattern.length() - (if suffix { 1 } else { 0 })
  guard end > start else { fail("empty serial pattern") }
  let text = pattern[start:end].to_owned()
  guard @async.with_timeout_opt(timeout, () => {
      for ;; {
        let line = self.lines.get()
        let matched = if prefix && suffix {
          line == text
        } else if prefix {
          line.has_prefix(text)
        } else if suffix {
          line.has_suffix(text)
        } else {
          line.contains(text)
        }
        if matched {
          break line
        }
      }
    })
    is Some(line) else {
    fail("missing serial output: " + pattern)
  }
  line
}

///|
struct Network {
  group : @async.TaskGroup
  dir : String
  scenario : String
  port : String
  mut monitor : @socket.Tcp?
  guests : Map[String, Console]
}

///|
async fn Network::start(self : Network, role : String) -> Console {
  let router = role == "router"
  let wired = self.scenario is ("offline" | "read-only")
  let wan = self.scenario == "wan"
  let dual = profile() is ("native" | "dns")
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
  if router && profile() != "combined" {
    cmd += " OPENLEPUS_SERVICES=" + profile()
  }
  let image = if !router {
    artifact("lab.cpio")
  } else if wired {
    wired_image(self.dir)
  } else {
    wired_image(self.dir, image="admin/router.cpio")
  }
  let args = qemu(image, cmd)
  let control = router &&
    (wan || (self.scenario == "interrupted" && profile() == "native"))
  // Have QEMU connect to the test. No guest monitor listens on the host.
  let listener = if control {
    Some(@socket.TcpServer(@socket.Addr::parse("127.0.0.1:0")))
  } else {
    None
  }
  defer (if listener is Some(server) { server.close() })
  if router {
    let cpus = match self.scenario {
      "absent" => "1"
      "unknown" => "2"
      _ => @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
    }
    guard cpus is ("1" | "2" | "3" | "4") else { fail("invalid CPU count") }
    args.append(["-smp", cpus])
    if listener is Some(server) {
      args.append([
        "-qmp",
        "tcp:127.0.0.1:" + server.local_addr().port.to_string(),
      ])
    }
    state_disk(args, self.dir, ro=self.scenario == "read-only")
  }
  let endpoint = (if router { "server=on" } else { "server=off" }) +
    ",addr.type=unix,addr.path=" +
    self.dir +
    "/"
  if role != "client" {
    link(
      args,
      "wan",
      (if wired { "11" } else { "01" }) + (if router { ":01" } else { ":02" }),
      endpoint + "wan",
      control~,
    )
  }
  if !wired && role != "upstream" {
    link(args, "lan", if router { "02:01" } else { "02:02" }, endpoint + "lan")
  }
  if role == "client" || (router && wired) {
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
      ",hostfwd=tcp:127.0.0.1:" +
      self.port +
      "-" +
      target +
      ":443",
      "-device",
      "virtio-net-device,netdev=" + name + ",mac=52:54:00:00:" + mac,
    ])
  }
  let machine = @lab.launch(self.group, "qemu-system-aarch64", args)
  let lines : @aqueue.Queue[String] = @aqueue.Queue(kind=DiscardOldest(4096))
  let console = { machine, lines, }
  self.guests[role] = console
  self.group.spawn_bg(no_wait=true, () => {
    defer lines.close()
    while machine.child.stdout.text.read_line() is Some(line) {
      lines.put(line.trim_end().to_owned())
    }
  })
  if listener is Some(server) {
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
async fn Console::milestones(self : Console, names : Array[String]) -> Unit {
  @async.with_timeout(50000, () => {
    let pending : Map[String, Bool] = Map([])
    for name in names {
      pending[name] = true
    }
    while !pending.is_empty() {
      let line = self.lines.get()
      pending.remove(
        if line.has_prefix("init: started pid=") {
          "init: started"
        } else {
          line
        },
      )
    }
  })
}

///|
async fn Network::prepare(self : Network) -> Unit {
  let router = self.start("router")
  if self.scenario is ("offline" | "read-only") {
    let events = [
      "routing ready wan=eth1 lan=eth0", "OpenLepus OS  manager ready",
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
async fn Console::lease(client : Console) -> String {
  let lease = client.until("^lease=10.42.0.")
  guard lease.strip_prefix("lease=10.42.0.") is Some(rest) &&
    rest.strip_suffix(" mask=255.255.255.0 gateway=10.42.0.1 dns=10.42.0.1")
    is Some(ip) else {
    fail("bad lease")
  }
  let host = @string.parse_int(ip)
  assert_true(host >= 100 && host <= 150)
  lease
}

///|
async fn Network::check_https(self : Network, first : Bool) -> String {
  let wired = self.scenario is ("offline" | "read-only")
  let ca = artifact(if wired { "wired/server.crt" } else { "admin/server.crt" })
  let origin = "https://127.0.0.1:" + self.port
  let checks = if first {
    [("GET", "/", 200)]
  } else {
    [
      ("POST", "/api/v1/update", 405),
      ("GET", "/api/v1/system", 200),
      ("POST", "/api/v1/wireless", 403),
      ("POST", "/api/v1/config", 403),
    ]
  }
  for (meth, path, code) in checks {
    let result = @process.run(
      "curl",
      [
        "-q",
        "--noproxy",
        "*",
        "--http1.1",
        "--cacert",
        ca,
        "-sS",
        "--max-time",
        "8",
        "-X",
        meth,
        "-D",
        "-",
        "-o",
        "/dev/null",
        "-w",
        "%{http_code}",
        origin + path,
      ],
      stdout=Collect,
      accepted_exit_code=c => c == 0,
    )
    let headers = result.stdout_text()
    assert_true(headers.has_suffix(code.to_string()), msg=path)
    assert_false(headers.to_lower().contains("www-authenticate:"))
  }
  if !first {
    return ""
  }
  let file = self.dir + "/key"
  for
    args in [
      ["x509", "-in", ca, "-pubkey", "-noout", "-out", file],
      ["pkey", "-pubin", "-in", file, "-outform", "DER", "-out", file + ".der"],
      ["dgst", "-sha256", "-binary", "-out", file + ".hash", file + ".der"],
    ] {
    ignore(@process.run("openssl", args, accepted_exit_code=c => c == 0))
  }
  @process.run(
    "openssl",
    ["base64", "-A", "-in", file + ".hash"],
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  ).stdout_text()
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
      match (op, rest) {
        ("lease", []) => vm.lease()
        ("renew", [dns]) => {
          vm.send("renew-lan")
          ignore(vm.until("^init: renew-lan$"))
          let lease = vm.lease()
          if dns == "true" {
            assert_eq(vm.until("^dns tcp wired "), "dns tcp wired ready")
          }
          assert_true(vm.until("^relay ") is ("relay ready" | "relay retained"))
          lease
        }
        ("command", [name]) => vm.command(name)
        ("send", [command]) => {
          vm.send(command)
          ""
        }
        ("starts", []) => {
          vm.milestones(["init: started", "OpenLepus OS  manager ready"])
          ""
        }
        ("expect" | "live", [text, ms]) => {
          if op == "live" {
            while vm.lines.try_get() is Some(_) {
              ()
            }
          }
          vm.until(text, timeout=@string.parse_int(ms))
        }
        _ => fail("invalid console request")
      }
    }
    _ => fail("invalid lab request")
  }
}
