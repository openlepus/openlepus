///|
priv struct Census {
  children : Map[String, Map[String, String]]
  at : Int64
  reference : String
  boot : String
  observer : Int32
  observer_ticks : Int64
  processes : Int32
  used : Int64
}

///|
async fn census(
  vm : @lab.Console,
  supervised~ : Bool = false,
  wakes~ : Bool = false,
) -> Census {
  let profile = @lab.profile()
  let names = ["init", "network", "manager", "https", "ntp"]
  if profile != "dns" {
    names.push("dhcp")
  }
  if profile != "dhcp" {
    names.push("dns")
  }
  @async.with_timeout(18000, () => {
    for ;; {
      let children : Map[String, Map[String, String]] = Map([])
      vm.send(if wakes { "snapshot-wakes" } else { "snapshot" })
      for ;; {
        let line = vm.until("^MC1 ", timeout=5000)
        if line.has_prefix("MC1 retry") {
          break
        }
        assert_false(line.has_prefix("MC1 error"))
        let fields : Map[String, String] = Map([])
        for part in line.split(" ") {
          if part.split_once("=") is Some((k, v)) {
            fields[k.to_owned()] = v.to_owned()
          }
        }
        if line.has_prefix("MC1 role=") {
          let role = fields["role"]
          assert_true(names.contains(role) && !children.contains(role))
          children[role] = fields
          continue
        }
        if !line.has_prefix("MC1 snapshot ") {
          continue
        }
        assert_eq(
          fields["layout"],
          if supervised {
            "single-lan"
          } else {
            "single"
          },
        )
        assert_eq(children.length(), names.length())
        assert_eq(children["init"]["pid"], "1")
        if profile == "native" {
          assert_eq(fields["dnsmasq"], "0")
          assert_eq(fields["provider"], "0")
        } else {
          assert_true(
            @string.parse_int(fields["dnsmasq"]) > 1 &&
            @string.parse_int(fields["provider"]) > 0,
          )
        }
        let mut total = 0
        for name in names {
          let child = children[name]
          assert_eq(
            child["exe"],
            if name == "init" {
              "/init"
            } else {
              "/sbin/lepus"
            },
          )
          let parent = match name {
            "init" => "0"
            "network" | "manager" => "1"
            "dhcp" | "dns" | "https" | "ntp" if supervised => "1"
            _ => children["network"]["pid"]
          }
          assert_eq(child["ppid"], parent)
          let uid = if name == "https" { "65534" } else { "0" }
          assert_eq(child["uid"], uid)
          assert_eq(child["gid"], uid)
          assert_eq(child["nnp"], if name == "init" { "0" } else { "1" })
          assert_true(@string.parse_int64(child["inode"]) > 0L)
          assert_true(@string.parse_int(child["pss"]) > 0)
          total += @string.parse_int(child["pss"])
          assert_true(child["pid"] != fields["dnsmasq"])
          for other in names {
            assert_eq(child["pid"] == children[other]["pid"], name == other)
            assert_eq(
              child["inode"] == children[other]["inode"],
              (name == "init") == (other == "init"),
            )
          }
        }
        assert_eq(total.to_string(), fields["total"])
        return {
          children,
          at: @string.parse_int64(fields["at"]),
          reference: fields["dnsmasq"],
          boot: fields["boot"],
          observer: @string.parse_int(fields["observer"]),
          observer_ticks: @string.parse_int64(fields["observer_ticks"]),
          processes: @string.parse_int(fields["processes"]),
          used: @string.parse_int64(fields["used"]),
        }
      }
      @async.sleep(150)
    }
  })
}

///|
fn Census::compare(
  self : Census,
  next : Census,
  replaced~ : String = "",
) -> Unit raise {
  assert_eq(self.reference, next.reference)
  for role, prior in self.children {
    let after = next.children[role]
    assert_eq(after["inode"], prior["inode"])
    assert_eq(after["pid"] == prior["pid"], role != replaced, msg=role)
    if role != replaced {
      assert_eq(after["start"], prior["start"])
    }
  }
}

///|
async fn Census::interrupt(
  self : Census,
  vm : @lab.Console,
  role : String,
) -> Unit {
  let pid = self.children[role]["pid"]
  let cmd = match role {
    "https" => "kill-httpd"
    "network" => "kill-owner"
    _ => "kill-" + role
  }
  vm.send(cmd)
  ignore(vm.until("^init: " + cmd + " pid=" + pid + "$"))
  ignore(vm.until("^MC1 reaped role=" + role + " pid=" + pid + "$"))
}

///|
/// Keep the observer outside the service archive and add the disposable
/// identity only to the final private root.
async fn provider_args(
  dir : String,
  supervised~ : Bool = false,
  reuse~ : Bool = false,
) -> Array[String] {
  let profile = @lab.profile()
  assert_true(profile is ("dhcp" | "dns" | "native"))
  let lines = []
  let base = @fs.read_text(@lab.artifact("wired/list"))
  let removed : Array[String] = []
  for line in base.split("\n") {
    match line.split(" ").to_array() {
      ["file", name, ..] if name is ("/sbin/init" | "/router" | "/network") =>
        removed.push(name.to_owned())
      _ => lines.push(line.to_owned())
    }
  }
  assert_eq(removed.length(), 3)
  for name in ["/network", "/router", "/sbin/init"] {
    assert_true(removed.contains(name))
  }
  @fs.write_text(
    dir + "/layout",
    if supervised {
      "single-lan\n"
    } else {
      "single\n"
    },
  )
  let build = @lab.artifact("aarch64")
  lines.append([
    "file /etc/lepus-layout " + dir + "/layout 0444 0 0",
    "file /init " + build + "/layouts/init 0755 0 0",
    "file /sbin/lepus " + build + "/lepus-maintenance 0755 0 0",
  ])
  async fn archive(name : String, entries : Array[String]) -> String {
    let path = dir + "/" + name
    let root = @lab.artifact(".")
    let list = (entries.join("\n") + "\n")
      .replace_all(old="${LAB_ROOT}", new=root)
      .replace_all(old="${OPENLEPUS_BUILD_DIR}", new=root)
    @fs.write_text(path + ".list", list)
    ignore(
      @process.run(
        @lab.artifact("kernel/out/usr/gen_init_cpio"),
        ["-t", "0", "-o", path + ".cpio", path + ".list"],
        cwd=@lab.root,
        accepted_exit_code=c => c == 0,
      ),
    )
    path + ".cpio"
  }
  let image = archive("root", lines)
  @shared.check_provider_image(
    @shared.open_archive(@fs.read_binary(image)),
    @lab.load("aarch64/layouts/init"),
    @lab.load("aarch64/lepus-maintenance"),
    supervised~,
  )
  let observer = archive("observer", [
    "file /observer " + build + "/layouts/observer 0755 0 0",
  ])
  let disk = @lab.pack_root(
    dir + "/root.sqfs",
    [image, @lab.artifact("wired/identity.cpio"), observer],
    services=profile,
  )
  let args = @lab.qemu(
    disk,
    "OPENLEPUS_ROLE=router mac80211_hwsim.radios=0 OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0 OPENLEPUS_SERVICES=" +
    profile,
  )
  let i = args.search("-append").unwrap() + 1
  args[i] = args[i].replace_all(old="init=/init", new="init=/observer")
  args.append(["-smp", @lab.router_cpus()])
  @lab.state_disk(args, dir, reuse~)
  @lab.link(
    args,
    "wan",
    "11:01",
    "server=on,addr.type=unix,addr.path=" + dir + "/wan",
  )
  args
}

///|
async test "independent workers preserve the wired lease and local DNS" {
  // Two additional independent reap windows and one healthy interval.
  let budget = if @lab.profile() == "native" { 164000 } else { 90000 }
  @lab.isolated(timeout=budget, (group, dir) => {
    let args = provider_args(dir)
    let listener = lan_listener(args)
    defer listener.close()
    let vm = @lab.console(group, args)
    defer @async.protect_from_cancel(() => vm.machine.stop())
    let peer = if @lab.profile() == "native" {
      Some(start_upstream(group, dir, vm))
    } else {
      None
    }
    defer @async.protect_from_cancel(() => {
      if peer is Some(upstream) {
        upstream.machine.stop()
      }
    })
    ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
    let socket = listener.accept()
    defer socket.close()
    let link = @network.Link::new(
      socket,
      b"\x52\x54\x00\x00\x12\x01",
      reference=@lab.profile() == "dns",
    )
    let ip = link.bind(10, "desk")
    async fn renew() {
      assert_eq(link.request(10, "desk", 3, Some(ip), unicast=true), ip)
    }
    async fn query(q : Bytes) -> Bytes {
      @network.udp(
        socket,
        @network.client(10),
        link.gateway,
        ip,
        @network.router_ip,
        49156,
        53,
        q,
      )
      let r = link.receive(10, ip, 53)
      assert_eq(@lab.u16(r, 0), @lab.u16(q, 0))
      r
    }
    async fn dns() {
      let q = @network.question(link.next_id(), "ready.openlepus.test", kind=16)
      let r = query(q)
      assert_eq(@lab.u16(r, 2) & 0x820f, 0x8000)
      assert_eq(@lab.u16(r, 6), 1)
      assert_eq(r[12:q.length()].to_owned(), q[12:].to_owned())
      assert_eq(r[r.length() - 6:].to_owned(), b"\x05wired")
    }
    dns()
    let q = @network.question(link.next_id(), "ready.openlepus.test", kind=16)
    let double = @lab.join_bytes([
      q[:4].to_owned(),
      @lab.word(2),
      q[6:].to_owned(),
      q[12:].to_owned(),
    ])
    let code = @lab.u16(query(double), 2) & 0x800f
    assert_true(code == 0x8001 || (@lab.profile() == "dhcp" && code == 0x8005))
    let mut before = census(vm)
    before.compare(census(vm))
    if peer is Some(upstream) {
      before.reject_duplicate(vm, supervised=false)
      dns()
      renew()
      let owner = before.children["network"]["pid"]
      takeover(upstream, vm, owner, link, ip)
      let replacement = census(vm)
      assert_not_eq(replacement.children["network"]["pid"], owner)
      for role in ["init", "manager"] {
        assert_eq(
          replacement.children[role]["pid"],
          before.children[role]["pid"],
        )
        assert_eq(
          replacement.children[role]["start"],
          before.children[role]["start"],
        )
      }
      renew()
      dns()
      before = replacement.exercise_watchdog(vm, dns, renew, supervised=false)
    }
    for role in ["dhcp", "dns", "ntp"] {
      if !before.children.contains(role) {
        continue
      }
      before.interrupt(vm, role)
      if role == "dhcp" {
        dns()
      } else {
        renew()
      }
      let after = census(vm)
      before.compare(after, replaced=role)
      renew()
      dns()
      after.compare(census(vm))
      before = after
    }
  })
}

///|
async test "leased ARM64 client resolves over TCP on the shared executable" {
  if @lab.profile() == "dhcp" {
    return
  }
  @lab.isolated(timeout=75000, (group, dir) => {
    let args = provider_args(dir)
    let lan = ",addr.type=unix,addr.path=" + dir + "/lan"
    @lab.link(args, "lan", "12:01", "server=on" + lan)
    let vm = @lab.console(group, args)
    defer @async.protect_from_cancel(() => vm.machine.stop())
    ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
    let before = census(vm)
    let client = @lab.qemu(
      @lab.artifact("lab.sqfs"),
      "OPENLEPUS_ROLE=lease OPENLEPUS_STATION=verify OPENLEPUS_DNS_PROBE=verify",
    )
    @lab.link(client, "lan", "02:02", "server=off" + lan)
    let peer = @lab.console(group, client)
    defer @async.protect_from_cancel(() => peer.machine.stop())
    ignore(peer.lease())
    tcp_ready(peer, "wired")
    before.compare(census(vm))
  })
}

///|
async test "HTTPS recovers without replacing LAN workers" {
  if @lab.profile() != "native" {
    return
  }
  let mode = @env.get_env_var("OPENLEPUS_SUPERVISION_SAMPLE")
  let wakes = mode == Some("schedstats")
  let sample = wakes || mode == Some("1")
  for supervised in [false, true] {
    @lab.isolated(timeout=if sample { 150000 } else { 60000 }, (group, dir) => {
      let args = provider_args(dir, supervised~)
      if wakes {
        let i = args.search("-append").unwrap() + 1
        args[i] = args[i] + " schedstats=enable"
      }
      let start = @async.now()
      let (vm, port) = https_lan(group, args)
      defer @async.protect_from_cancel(() => vm.machine.stop())
      vm.milestones([
        "routing ready wan=eth1 lan=eth0", "OpenLepus Router  manager ready",
      ])
      let ready = @async.now()
      let ca = @lab.artifact("wired/server.crt")
      ignore(@lab.check_https(dir, port, ca, true))
      if sample {
        sample_idle(
          vm,
          supervised~,
          wakes~,
          ready - start,
          @async.now() - start,
        )
      }
      let before = census(vm, supervised~)
      before.interrupt(vm, "https")
      let after = census(vm, supervised~)
      before.compare(after, replaced="https")
      ignore(@lab.check_https(dir, port, ca, true))
      after.compare(census(vm, supervised~))
      if supervised {
        after.interrupt(vm, "network")
        ignore(@lab.check_https(dir, port, ca, true))
        ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
        let changed = census(vm, supervised~)
        after.compare(changed, replaced="network")
        let manager = changed.children["manager"]["pid"]
        vm.send("restart")
        ignore(vm.until("^MC1 reaped role=manager pid=" + manager + "$"))
        // A new PID can precede the manager accepting authenticated peers.
        ignore(vm.until("^OpenLepus Router  manager ready$"))
        changed.compare(census(vm, supervised~), replaced="manager")
        ignore(@lab.check_https(dir, port, ca, true))
      }
    })
  }
}

///|
async test "PID 1 retains native DHCP and DNS across Network replacement" {
  if @lab.profile() != "native" {
    return
  }
  @lab.isolated(timeout=164000, (group, dir) => {
    let args = provider_args(dir, supervised=true)
    let listener = lan_listener(args)
    defer listener.close()
    let vm = @lab.console(group, args)
    defer @async.protect_from_cancel(() => vm.machine.stop())
    let upstream = start_upstream(group, dir, vm)
    defer @async.protect_from_cancel(() => upstream.machine.stop())
    ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
    let socket = listener.accept()
    defer socket.close()
    let link = @network.Link::new(
      socket,
      b"\x52\x54\x00\x00\x12\x01",
      timeout=1000,
    )
    let ip = link.bind(10, "desk")
    async fn dns() {
      link.lookup(10, ip, "desk", Some(ip))
    }
    dns()
    let before = census(vm, supervised=true)
    before.reject_duplicate(vm, supervised=true)
    let owner = before.children["network"]["pid"]
    takeover(upstream, vm, owner, link, ip, during=() => {
      dns()
      assert_eq(link.request(10, "desk", 3, Some(ip), unicast=true), ip)
    })
    let after = census(vm, supervised=true)
    assert_not_eq(after.children["network"]["pid"], owner)
    for role in ["init", "manager", "dhcp", "dns", "https", "ntp"] {
      for key in ["pid", "start", "inode"] {
        assert_eq(before.children[role][key], after.children[role][key])
      }
    }
    assert_eq(link.request(10, "desk", 3, Some(ip), unicast=true), ip)
    dns()
    after.interrupt(vm, "dhcp")
    let renewed = census(vm, supervised=true)
    after.compare(renewed, replaced="dhcp")
    renewed.interrupt(vm, "dns")
    let recovered = census(vm, supervised=true)
    renewed.compare(recovered, replaced="dns")
    dns()
    let healthy = recovered.exercise_watchdog(
      vm,
      dns,
      () => assert_eq(link.request(10, "desk", 3, Some(ip), unicast=true), ip),
      supervised=true,
    )

    let manager = healthy.children["manager"]["pid"]
    vm.send("restart")
    ignore(vm.until("^MC1 reaped role=manager pid=" + manager + "$"))
    dns()
    assert_eq(link.request(10, "desk", 3, Some(ip), unicast=true), ip)
    let restarted = census(vm, supervised=true)
    healthy.compare(restarted, replaced="manager")
    restarted.interrupt(vm, "ntp")
    let latest = census(vm, supervised=true)
    restarted.compare(latest, replaced="ntp")

    // Observe waitpid for every direct child before PID 1 requests reboot.
    let pending = ["network", "manager", "dhcp", "dns", "https", "ntp"].map(role => {
      latest.children[role]["pid"]
    })
    vm.send("reboot")
    @async.with_timeout(12000, () => {
      for ;; {
        let line = vm.until("^init: ")
        if line == "init: reboot" {
          break
        }
        if line.split(" ").to_array() is ["init:", "reaped", pid, _] {
          pending.retain(value => "pid=" + value != pid.to_owned())
        }
      }
    })
    assert_eq(pending, [])
  })
}

///|
/// Connect the WAN peer while the router is still booting. Starting it
/// after the census can exhaust neighbor discovery before the first UDP
/// packet. The init banner proves the QEMU socket is already listening.
async fn start_upstream(
  group : @async.TaskGroup,
  dir : String,
  vm : @lab.Console,
) -> @lab.Console {
  ignore(vm.until("^init: ready pid=1$"))
  let peer = @lab.qemu(
    @lab.artifact("lab.sqfs"),
    "OPENLEPUS_STATION=verify OPENLEPUS_ROLE=upstream OPENLEPUS_FORWARDING=1",
  )
  @lab.link(
    peer,
    "wan",
    "11:02",
    "server=off,addr.type=unix,addr.path=" + dir + "/wan",
  )
  @lab.console(group, peer)
}

///|
async fn takeover(
  upstream : @lab.Console,
  vm : @lab.Console,
  owner : String,
  link : @network.Link,
  ip : Bytes,
  during? : async () -> Unit,
) -> Unit {
  // The upstream replies only to sequences translated to the WAN IP.
  // Keep the same UDP flow alive across the actual owner exit.
  ignore(upstream.until("^forwarding upstream ready$"))
  async fn path() -> String {
    vm.send("wired-path")
    let line = vm.until("^MC1 path ", timeout=3000)
    guard line.has_prefix("MC1 path sockets=") else { fail(line) }
    line
  }
  link.forward(10, ip, 0UL)
  let initial = if during is Some(_) { Some(path()) } else { None }
  vm.send("kill-owner")
  ignore(vm.until("^init: kill-owner pid=" + owner + "$"))
  let mut reaped = None
  let mut probed = false
  let mut ready = false
  @async.with_task_group(tasks => {
    let observer = tasks.spawn(() => {
      ignore(vm.until("^MC1 reaped role=network pid=" + owner + "$"))
      reaped = Some(@async.now())
      if initial is Some(expected) {
        assert_eq(path(), expected)
      }
      ignore(vm.until("^retained static forwarding$"))
      ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
      ready = true
    })
    let mut sent = 0UL
    let mut delayed = 0
    let mut worst = 0L
    let mut received = 0UL
    defer println(
      "takeover NAT supervised=\{during is Some(_)} sent=\{sent} replies=\{received} missing=\{sent-received} at_least_100_ms=\{delayed} max_ms=\{worst}",
    )
    while !ready {
      let started = @async.now()
      sent += 1UL
      link.forward(10, ip, sent)
      received += 1UL
      let elapsed = @async.now() - started
      worst = worst.max(elapsed)
      if elapsed >= 100L {
        delayed += 1
      }
      // One link reader owns all replies. Never let a concurrent
      // DHCP or DNS receive consume a numbered forwarding packet.
      if !probed && reaped is Some(at) && during is Some(check) {
        check()
        let gap = @async.now() - at
        guard !ready && gap < 1500L else { fail("missed controller backoff") }
        println("takeover lease and DNS completed after reap ms=\{gap}")
        probed = true
      }
      let wait = 100L - (@async.now() - started)
      if wait > 0L {
        @async.sleep(wait.to_int())
      }
    }
    observer.wait()
    if initial is Some(expected) {
      assert_eq(path(), expected)
    }
    assert_true(sent > 0UL)
    link.forward(10, ip, sent + 1UL)
    assert_eq(probed, during is Some(_))
  })
}

///|
/// Native progress counts voluntary context switches of the main thread.
async fn sample_idle(
  vm : @lab.Console,
  supervised~ : Bool,
  wakes~ : Bool,
  ready_ms : Int64,
  https_ms : Int64,
) -> Unit {
  @async.sleep(5000)
  let before = census(vm, supervised~, wakes~)
  @async.sleep(60000)
  let after = census(vm, supervised~, wakes~)
  before.compare(after)
  let elapsed = after.at - before.at
  guard elapsed >= 59000L && elapsed <= 65000L else {
    fail("invalid observation interval")
  }
  println(
    "sample cpus=\{@lab.router_cpus()} supervised=\{supervised} ready_ms=\{ready_ms} https_ms=\{https_ms} window_ms=\{elapsed}",
  )
  for name, initial in before.children {
    let last = after.children[name]
    fn delta(key : String) -> Int64 raise {
      let change = @string.parse_int64(last[key]) -
        @string.parse_int64(initial[key])
      guard change >= 0L else { fail("counter regressed") }
      change
    }
    let extra = if wakes {
      guard initial.get("threads") is Some(ids) &&
        last.get("threads") == Some(ids) else {
        fail("missing scheduler counters or changed threads for \{name}")
      }
      let n = delta("wakes")
      " wakeups=\{n}"
    } else {
      ""
    }
    let cpu = delta("ticks")
    let switches = delta("progress")
    let pss = last["pss"]
    println(
      "cost role=\{name} pss_kib=\{pss} cpu_ticks=\{cpu} voluntary=\{switches}\{extra}",
    )
  }
}

///|
async fn Census::reject_duplicate(
  before : Census,
  vm : @lab.Console,
  supervised~ : Bool,
) -> Unit {
  // A sibling launched under PID 1 has a valid parent and executable.
  // It must exit before touching the live owner's workers or inbox.
  vm.send("duplicate-owner")
  let contender = vm.until("^MC1 duplicate pid=").split("=").to_array()[1].to_owned()
  assert_true(@string.parse_int(contender) > 1)
  assert_true(contender != before.children["network"]["pid"])
  ignore(
    vm.until("^init: reaped pid=" + contender + " status=64$", timeout=5000),
  )
  before.compare(census(vm, supervised~))
}

///|
/// The controller journal and census both use guest uptime. Host client
/// latency is measured separately, never subtracted from a guest timestamp.
async fn recovery_events(
  vm : @lab.Console,
  since : Int32,
) -> Array[(Int32, String, Int64)] {
  vm.send("recovery")
  let line = vm.until("^MC1 ", timeout=3000)
  guard line.strip_prefix("MC1 recovery events=") is Some(rows) else {
    fail("missing recovery journal")
  }
  let events = []
  for row in rows.split(",") {
    if row.is_empty() {
      continue
    }
    guard row.split(":").to_array() is [seq, kind, at] else {
      fail("invalid recovery event")
    }
    let id = @string.parse_int(seq)
    if id > since {
      events.push((id, kind.to_owned(), @string.parse_int64(at)))
    }
  }
  events
}

///|
/// A supervised worker may still be starting at the immediate readback.
/// Wait only for publication after the client has independently succeeded.
async fn verified_recovery(
  vm : @lab.Console,
  since : Int32,
  earliest_ms : Int64,
) -> Int32 {
  @async.with_timeout(15000, () => {
    for ;; {
      let rows = recovery_events(vm, since)
      if rows.last() is Some((id, "Recovered", last)) {
        guard rows is [(_, "Missing", first), (_, "Repairing", attempt), ..] &&
          first >= earliest_ms / 1000L &&
          first <= attempt &&
          attempt <= last else {
          fail("recovery without a current attempt")
        }
        println(
          "LAN recovery first_s=\{first} confirmed_s=\{last} events=\{rows.length()}",
        )
        break id
      }
      @async.sleep(200)
    }
  })
}

///|
async fn Census::exercise_watchdog(
  self : Census,
  vm : @lab.Console,
  dns : async () -> Unit,
  renew : async () -> Unit,
  supervised~ : Bool,
) -> Census {
  let mut before = self
  let mut cursor = match recovery_events(vm, 0).last() {
    Some((id, _, _)) => id
    None => 0
  }
  let pid = before.children["dns"]["pid"]
  vm.send("brief-dns")
  ignore(vm.until("^init: brief-dns pid=" + pid + "$", timeout=16000))
  ignore(vm.until("^MC1 resumed role=dns pid=" + pid + "$", timeout=32000))
  dns()
  renew()
  before.compare(census(vm, supervised~))
  for attempt in 1..<4 {
    if attempt == 3 {
      // Exercise five normal two-second probe intervals before the
      // last fault. Check continuity, including the process lifetimes.
      for _ in 0..<5 {
        @async.sleep(2000)
        dns()
      }
      renew()
      before.compare(census(vm, supervised~))
    }
    for (id, kind, _) in recovery_events(vm, cursor) {
      // A previous process exit may still have a pending readback.
      assert_eq(attempt, 1)
      assert_eq(kind, "Recovered")
      cursor = id
    }
    let child = before.children["dns"]["pid"]
    vm.send("pause-dns")
    ignore(vm.until("^init: pause-dns pid=" + child + "$"))
    let paused = @async.now()
    assert_true(@async.with_timeout_opt(250, dns) is None)
    renew()
    ignore(vm.until("^MC1 reaped role=dns pid=" + child + "$", timeout=32000))
    let reaped = @async.now()
    let after = census(vm, supervised~)
    before.compare(after, replaced="dns")
    let replaced = @async.now()
    dns()
    let answered = @async.now()
    renew()
    dns()
    after.compare(census(vm, supervised~))
    cursor = verified_recovery(vm, cursor, before.at)
    println(
      "DNS suspension missed=1 supervised=\{supervised} attempt=\{attempt} elapsed ms reap=\{reaped-paused} replacement=\{replaced-paused} answer=\{answered-paused}",
    )
    before = after
  }
  before
}

///|
async fn lan_listener(args : Array[String]) -> @socket.TcpServer {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  @lab.link(
    args,
    "lan",
    "12:01",
    "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
    listener.local_addr().port.to_string(),
  )
  listener
}

///|
async test "wired layout rollback preserves offline leases in both directions" {
  guard @lab.profile() == "native" else { return }
  @lab.isolated(timeout=90000, (group, dir) => {
    let prior = []
    for index, supervised in [false, true, false] {
      let args = provider_args(dir, supervised~, reuse=index > 0)
      let listener = lan_listener(args)
      defer listener.close()
      let vm = @lab.console(group, args)
      defer @async.protect_from_cancel(() => vm.machine.stop())
      ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
      let socket = listener.accept()
      defer socket.close()
      let link = @network.Link::new(
        socket,
        b"\x52\x54\x00\x00\x12\x01",
        timeout=1000,
      )
      let client = 10 + index
      let name = "desk" + index.to_string()
      let ip = link.bind(client, name)
      // The earlier clients stay offline. Their names and addresses must
      // come from durable leases, even after returning to the first layout.
      for old, address in prior {
        assert_not_eq(ip, address)
        link.lookup(client, ip, "desk" + old.to_string(), Some(address))
      }
      link.lookup(client, ip, name, Some(ip))
      prior.push(ip)
      ignore(census(vm, supervised~))
    }
  })
}

///|
async test "supervised wired trials preserve the original confirmation window" {
  guard @lab.profile() == "native" else { return }
  @lab.isolated(timeout=115000, (group, dir) => {
    let args = provider_args(dir, supervised=true)
    let (vm, port) = https_lan(group, args)
    defer @async.protect_from_cancel(() => vm.machine.stop())
    vm.milestones([
      "routing ready wan=eth1 lan=eth0", "OpenLepus Router  manager ready",
    ])
    let origin = "https://127.0.0.1:" + port
    async fn post(path : String, body : String, expected : String) {
      let answer = @process.run(
        "curl",
        [
          "-q",
          "--noproxy",
          "*",
          "--http1.1",
          "--cacert",
          @lab.artifact("wired/server.crt"),
          "-sS",
          "--max-time",
          "8",
          "-H",
          "Origin: " + origin,
          "-H",
          "Content-Type: application/json",
          "--data-binary",
          body,
          "-w",
          "%{http_code}",
          origin + "/api/v1/" + path,
        ],
        stdout=Collect,
        accepted_exit_code=c => c == 0,
      )
      assert_true(
        answer.stdout_text().has_suffix(expected),
        msg=answer.stdout_text(),
      )
    }
    async fn ticket(last : String) -> String {
      vm.send("trial")
      let line = vm.until("^MC1 trial ", timeout=3000)
      guard line.split(" ").to_array() is ["MC1", "trial", pool, deadline, id] &&
        pool == last else {
        fail(line)
      }
      if id == "-" {
        assert_eq(deadline.to_owned(), "0")
        return ""
      }
      assert_eq(id.length(), 36)
      "{\"deadline\":" +
      deadline.to_owned() +
      ",\"trial_id\":\"" +
      id.to_owned() +
      "\"}"
    }
    async fn begin(last : String, mode : String) -> String {
      let settings =
        $|{"wan_mode":"\{mode}","wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1","resolver":"192.0.2.1","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"\{last}","allow_http":true}
      post("config", settings, "202")
      ignore(vm.until("^settings pending$", timeout=16000))
      let token = ticket(last)
      assert_false(token.is_empty())
      token
    }
    async fn apply(last : String) -> String {
      let prior = census(vm, supervised=true)
      let token = begin(last, "Static")
      let before = census(vm, supervised=true)
      prior.compare(before, replaced="dhcp")
      before.interrupt(vm, "network")
      ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
      assert_eq(ticket(last), token)
      before.compare(census(vm, supervised=true), replaced="network")
      token
    }
    let first = apply("10.42.0.160")
    post("confirm", first, "202")
    ignore(vm.until("^settings committed$", timeout=6000))
    assert_eq(ticket("10.42.0.160"), "")
    let second = apply("10.42.0.170")
    post("confirm", first, "409")
    assert_eq(ticket("10.42.0.170"), second)
    // A 202 acknowledges delivery. The owner still needs fresh evidence
    // before persisting a configuration with a broken forwarding path.
    async fn disable_forwarding() {
      vm.send("disable-forwarding")
      ignore(vm.until("^MC1 forwarding disabled$", timeout=3000))
    }
    disable_forwarding()
    post("confirm", second, "202")
    assert_eq(vm.until("^settings ", timeout=40000), "settings restored")
    vm.send("wired-path")
    let sockets = vm.until("^MC1 path sockets=", timeout=3000)
    assert_eq(ticket("10.42.0.160"), "")
    post("confirm", second, "409")

    // Break only forwarding while no Network owner can repair it. The
    // successor must restore the switch without cycling any listener.
    let confirmed = census(vm, supervised=true)
    confirmed.interrupt(vm, "network")
    disable_forwarding()
    ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
    vm.send("wired-path")
    assert_eq(vm.until("^MC1 path ", timeout=3000), sockets)
    confirmed.compare(census(vm, supervised=true), replaced="network")
    assert_eq(ticket("10.42.0.160"), "")

    // No upstream server is present. Verify that changing the mode alone
    // can commit while discovery is waiting for the first lease.
    let dynamic = begin("10.42.0.160", "Dhcp")
    post("confirm", dynamic, "202")
    assert_eq(vm.until("^settings ", timeout=6000), "settings committed")
    assert_eq(ticket("10.42.0.160"), "")
  })
}

///|
/// No dashboard or management subscription drives the lease transition.
/// Both upstream addresses require a default route. The clock peer accepts
/// only the new WAN source, and the first DNS answer is still cacheable.
async test "WAN lease replacement moves DNS and time without replacing LAN workers" {
  wan_transition(supervised=false)
}

///|
async test "a fresh WAN grant after Network replacement preserves both leased clients" {
  wan_transition(supervised=true)
}

///|
async fn wan_transition(supervised~ : Bool) -> Unit {
  guard @lab.profile() == "native" else { return }
  @lab.isolated(timeout=230000, (group, dir) => {
    let args = provider_args(dir, supervised~)
    let i = args.search("-append").unwrap() + 1
    args[i] += " OPENLEPUS_DEFAULT_WAN=dhcp"
    let listener = lan_listener(args)
    defer listener.close()
    let vm = @lab.console(group, args)
    defer @async.protect_from_cancel(() => vm.machine.stop())
    ignore(vm.until("^init: ready pid=1$"))
    let peer = @lab.qemu(
      @lab.artifact("lab.sqfs"),
      "OPENLEPUS_ROLE=upstream OPENLEPUS_STATION=verify OPENLEPUS_UPLINK=verify",
    )
    @lab.link(
      peer,
      "wan",
      "11:02",
      "server=off,addr.type=unix,addr.path=" + dir + "/wan",
    )
    let upstream = @lab.console(group, peer)
    defer @async.protect_from_cancel(() => upstream.machine.stop())
    ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
    let socket = listener.accept()
    defer socket.close()
    let link = @network.Link::new(
      socket,
      b"\x52\x54\x00\x00\x12\x01",
      timeout=1000,
    )
    let desk = link.bind(10, "desk")
    let phone = link.bind(11, "phone")
    assert_not_eq(desk, phone)
    async fn local_once(n : Int32, ip : Bytes, name : String, other : Bytes) {
      let query = @network.question(link.next_id(), name)
      @network.udp(
        socket,
        @network.client(n),
        link.gateway,
        ip,
        link.scope.server,
        49156,
        53,
        query,
      )
      assert_eq(link.receive(n, ip, 53), @network.answer(query, Some(other)))
    }
    let mut phase = "initial upstream"
    let mut refusals = 0
    errdefer println(
      "WAN supervised=\{supervised} phase=\{phase} DNS refusals=\{refusals}",
    )
    async fn external(
      n : Int32,
      address : Bytes,
      origin : Bytes,
      recovery : Bool,
    ) {
      let start = @async.now()
      for ;; {
        let query = @network.question(link.next_id(), "transfer.example.com")
        @network.udp(
          socket,
          @network.client(n),
          link.gateway,
          address,
          link.scope.server,
          49156,
          53,
          query,
        )
        let record = @network.dns_record(1, origin, ttl=300)
        let response = link.receive(n, address, 53)
        // Only after explicitly killing DNS, allow a new instance to
        // refuse forwarding until Network verifies the current lease.
        if recovery && response == @network.answer(query, None, auth=false) {
          refusals += 1
          local_once(10, desk, "phone.lan.test", phone)
          @async.sleep(100)
          continue
        }
        assert_eq(
          response,
          @network.dns_answer(query, record~, aa=true, ra=false),
        )
        if recovery {
          println(
            "DNS restart refused=\{refusals} restored_ms=\{@async.now()-start}",
          )
        }
        break
      }
    }
    ignore(upstream.until("^uplink clock 203.0.113.123 source=192.0.2.40$"))
    external(10, desk, b"\xcb\x00\x71\x50", false)
    phase = "initial census"
    let before = census(vm, supervised~)
    upstream.send("uplink-next")
    ignore(upstream.until("^uplink ready 198.51.100.1$"))
    phase = "WAN change"
    let start = @async.now()
    if supervised {
      before.interrupt(vm, "network")
    }
    let mut changed = false
    let mut probes = 0
    let worst = [0L, 0L]
    let attempts = [0, 0]
    let replies = [0, 0]
    defer (for i, latency in worst {
      println(
        "WAN client=\{i+10} attempts=\{attempts[i]} valid=\{replies[i]} missed=\{attempts[i]-replies[i]} worst_ms=\{latency}",
      )
    })
    @async.with_task_group(tasks => {
      tasks.spawn_bg(() => {
        ignore(
          upstream.until(
            "^uplink clock 203.0.113.124 source=198.51.100.60$",
            timeout=165000,
          ),
        )
        println("WAN new source observed ms=\{@async.now()-start}")
        changed = true
      })
      // One query per client per round. A retry could mask a missed
      // response during takeover. Keep sampling across the startup delay.
      while !changed || (supervised && @async.now() - start < 7500L) {
        for
          (n, ip, name, other) in [
            (10, desk, "phone.lan.test", phone),
            (11, phone, "desk.lan.test", desk),
          ] {
          let sent = @async.now()
          attempts[n - 10] += 1
          local_once(n, ip, name, other)
          replies[n - 10] += 1
          worst[n - 10] = worst[n - 10].max(@async.now() - sent)
          if probes == 0 {
            println("WAN client=\{n} first local DNS ms=\{@async.now()-start}")
          }
        }
        probes += 1
        @async.sleep(if supervised { 100 } else { 1000 })
      }
    })
    assert_true(probes > 0)
    phase = "new upstream"
    external(11, phone, b"\xcb\x00\x71\x51", false)
    phase = "lease renewals"
    assert_eq(link.request(10, "desk", 3, Some(desk), unicast=true), desk)
    assert_eq(link.request(11, "phone", 3, Some(phone), unicast=true), phone)
    if supervised {
      ignore(vm.until("^retained LAN during WAN discovery$"))
      ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
    }
    phase = "controller census"
    let after = census(vm, supervised~)
    before.compare(after, replaced=if supervised { "network" } else { "" })
    if supervised {
      // Reopen the same upstream after the reaping event so a queued
      // observation from the old clock cannot satisfy this check.
      phase = "clock restart"
      after.interrupt(vm, "ntp")
      upstream.send("uplink-next")
      ignore(upstream.until("^uplink ready 198.51.100.1$"))
      ignore(
        upstream.until(
          "^uplink clock 203.0.113.124 source=198.51.100.60$",
          timeout=35000,
        ),
      )
      let clock = census(vm, supervised=true)
      after.compare(clock, replaced="ntp")
      phase = "DNS restart"
      clock.interrupt(vm, "dns")
      let restored = census(vm, supervised=true)
      clock.compare(restored, replaced="dns")
      phase = "local name after restart"
      link.lookup(10, desk, "phone", Some(phone))
      phase = "forwarding after restart"
      @async.with_timeout(5000, () => {
        external(11, phone, b"\xcb\x00\x71\x51", true)
      })
    }
  })
}
