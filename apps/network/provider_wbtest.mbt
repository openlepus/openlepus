///|
test "DNS selection is independent of the two DHCP providers" {
  for option in ["dns", "native"] {
    let lan = Listeners::new(Lan, option=Some(option))
    let radio = Listeners::new(Radio, option=Some(option))
    assert_eq(lan.layout, Split)
    assert_true(lan.worker(Dns) is Dnsd(Lan))
    assert_true(radio.worker(Dns) is Dnsd(Radio))
    assert_eq(lan.worker(Dns).dns_marker(), "wired")
    assert_eq(radio.worker(Dns).dns_marker(), "wireless")
    let board = { ..wired_ports(Some("eth1"), Some("eth0")), services: lan, }
    let lab = { ..lab_ports("eth1", "eth0"), services: lan, }
    let fixed = alternative_settings()
    let leased = { ..fixed, wan_mode: Dhcp, }
    assert_eq(board.lan_dns_args(fixed), [
      "--pid-file=/run/dns.pid",
      "eth0",
      fixed.lan,
      "board",
      fixed.resolver,
      "eth1",
    ])
    assert_eq(lab.lan_dns_args(leased), [
      "--pid-file=/run/dns.pid",
      "eth0",
      fixed.lan,
      "lab",
      "lease",
      "eth1",
    ])
    let dhcp = board.lan_dns_args(fixed, role=Dhcp)
    let saved = {
      ..fixed,
      reservations: [{ mac: "02:00:00:00:00:ab", address: fixed.first, }],
    }
    assert_eq(board.lan_dns_args(saved), board.lan_dns_args(fixed))
    let inherited = board.lan_dns_args(saved, role=Dhcp)
    if option == "native" {
      assert_true(lan.worker(Dhcp) is Dhcpd(Lan))
      assert_true(radio.worker(Dhcp) is Dhcpd(Radio))
      assert_eq(radio.radio_args(Dhcp), [
        "--pid-file=/run/wlan-dhcp.pid", "wlan0", "10.43.0.1", "255.255.255.0", "10.43.0.20",
        "10.43.0.80",
      ])
      // The owner supplies the list privately. Never expose it in argv.
      assert_eq(inherited, dhcp)
      assert_eq(dhcp, [
        "--pid-file=/run/dhcp.pid",
        "eth0",
        fixed.lan,
        "255.255.254.0",
        fixed.first,
        fixed.last,
      ])
    } else {
      assert_true(lan.worker(Dhcp) is LanDhcp)
      assert_true(radio.worker(Dhcp) is RadioDhcp)
      assert_true(radio.radio_args(Dhcp).contains("--port=0"))
      assert_true(dhcp.contains("--port=0"))
      assert_true(
        inherited.contains("--dhcp-host=02:00:00:00:00:ab," + fixed.first),
      )
    }
    assert_eq(radio.radio_args(Dns), [
      "--pid-file=/run/wlan.pid", "wlan0", "10.43.0.1", "lab", "local", "-",
    ])
  }
}

///|
test "readback requires the configured role, path, PID argument and subnet" {
  for shared in [false, true] {
    for subnet in [@service.Lan, Radio] {
      let provider = Daemon::Dnsd(subnet)
      let (path, prefix) = provider.entry(shared~)
      let change = if subnet == Lan {
        ["--pid-file=/run/dns.pid", "eth1", "10.42.0.1", "lab", "lease", "eth0"]
      } else {
        ["--pid-file=/run/wlan.pid", "wlan0", "10.43.0.1", "lab", "local", "-"]
      }
      let args = [path, ..prefix, ..change]
      let command = args.join("\u0000") + "\u0000"
      assert_true(provider.native_command(path, command, shared~))
      assert_false(provider.native_command("/bin/other", command, shared~))
      assert_false(provider.native_command(path, command, shared=!shared))
      assert_false(provider.native_command(path, args.join("\u0000"), shared~))
      assert_false(
        provider.native_command(path, command + "extra\u0000", shared~),
      )
      let other = Daemon::Dnsd(if subnet == Lan { Radio } else { Lan })
      assert_false(other.native_command(path, command, shared~))
      assert_false(Daemon::Dhcpd(subnet).native_command(path, command, shared~))
      if shared {
        for
          role in [
            "manager", "network", "dhcpd", "httpd", "dns", "renew", "bound", "",
          ] {
          args[1] = role
          assert_false(
            provider.native_command(
              path,
              args.join("\u0000") + "\u0000",
              shared~,
            ),
          )
        }
      }
    }
  }
}

///|
extern "C" fn test_signal_child(pid : Int32, signal : Int32) -> Int32 = "kill"

///|
/// Mirror a complete frame or return deliberately incorrect evidence.
async fn test_channel(
  group : @async.TaskGroup,
  services : Listeners,
  reply~ : String = "1",
) -> DnsChannel {
  let script =
    #|printf 1
    #|if [ "$1" = 1 ]; then
    #|  head -c 16
    #|else
    #|  head -c 16 >/dev/null
    #|  printf '%s' "$1"
    #|fi
    #|cat >/dev/null
    #|exit 1
  let process = @process.spawn(
    group,
    "/bin/sh",
    ["-c", script, "dns", reply],
    stdin=FeedFromParent,
    stdout=Collect,
    no_wait=true,
    cancel_handler=@process.hard_cancel(),
  )
  assert_eq(process.stdout.read_exactly(1), b"1")
  {
    owner: Child(process),
    instance: @service.capture(services.dns),
    generation: 1UL,
    installed: Some(services.desired),
    watch: Starting,
  }
}

///|
async test "lease reload is scoped to the current epoch and exact child" {
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let services = Listeners::new(Lan, option=Some("native"))
      services.attach(group)
      services.dns.start()
      let channel = test_channel(group, services)
      let pid = channel.owner.child().pid
      let sent : Array[Int32] = []
      async fn send(child : @process.Process, frame : Bytes) -> Unit {
        sent.push(child.pid)
        send_reload(child, frame)
      }
      services.channel = Some({ ..channel, installed: None, })
      services.reload_channel(() => fail("static source consulted"), send~)
      assert_eq(channel.generation, 1UL)
      assert_eq(sent, [])
      services.channel = Some(channel)
      services.desired = {
        primary: Some("192.0.2.53"),
        alternate: Some("192.0.2.54"),
      }
      services.reload_channel(() => Some(pid), send~)
      assert_eq(channel.installed, Some(services.desired))
      assert_eq(channel.generation, 2UL)
      assert_eq(sent, [pid])
      assert_true(services.current(channel))
      services.dns.stop()
      services.dns.start()
      services.reload_channel(() => fail("retired source consulted"), send~)
      assert_eq(sent, [pid])
      services.retire(Dns)
      assert_true(channel.owner.child().wait() is (1 | -9))
      let next = test_channel(group, services)
      services.channel = Some(next)
      assert_false(next.owner.child().pid == pid)
      // Force the permitted hard-stop path instead of depending on whether
      // this host schedules a graceful EOF before the owner's 250 ms limit.
      assert_eq(test_signal_child(next.owner.child().pid, 19), 0)
      services.reload_channel(() => Some(pid), send~)
      assert_true(services.channel is None)
      assert_eq(sent, [pid])
      assert_eq(next.owner.child().wait(), -9)
    })
  })
}

///|
async test "scoped DNS replacement joins its owned child before launching" {
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let services = Listeners::new(Lan, option=Some("native"))
      services.attach(group)
      services.dns.start()
      services.dhcp.start()
      let peer = services.dhcp.snapshot()
      let old = test_channel(group, services)
      services.channel = Some(old)
      let instance = @service.capture(services.dns)
      services.start(
        repair=false,
        replace=Some(instance),
        retire_existing=Some(role => services.retire(role)),
        launch=role => {
          assert_eq(role, Dns)
          assert_true(old.owner.child().try_wait() is Some(_))
          assert_false(services.current(old))
          services.channel = Some(test_channel(group, services))
        },
        retire=role => services.retire(role),
      )
      assert_eq(services.dhcp.snapshot(), peer)
      assert_true(services.channel is Some(_))
      assert_false(@service.observe(services.dns, instance, Some(Ready)))
      services.retire(Dns)
    })
  })
}

///|
async fn failed_dns_replacement(
  group : @async.TaskGroup,
  services : Listeners,
  retire~ : async (@service.Role) -> Unit,
) -> (@service.Instance, DnsChannel) {
  let instance = @service.capture(services.dns)
  let mut failed_child : DnsChannel? = None
  let failed = try {
    services.start(
      repair=false,
      replace=Some(instance),
      retire_existing=Some(role => services.retire(role)),
      launch=_ => {
        let child = test_channel(group, services)
        failed_child = Some(child)
        services.channel = Some(child)
        fail("failed after child start")
      },
      retire~,
    )
    false
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => true
  }
  assert_true(failed)
  guard failed_child is Some(child) else { fail("missing failed child") }
  (instance, child)
}

///|
async test "DNS replacement retry joins a failed child before relaunch" {
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let services = Listeners::new(Lan, option=Some("native"))
      services.attach(group)
      services.dns.start()
      services.dhcp.start()
      let peer = services.dhcp.snapshot()
      let old = test_channel(group, services)
      services.channel = Some(old)
      let (instance, child) = failed_dns_replacement(group, services, retire=role => {
        services.retire(role)
      })
      assert_true(old.owner.child().try_wait() is Some(_))
      assert_true(child.owner.child().try_wait() is Some(_))
      assert_true(services.channel is None)
      services.start(
        repair=false,
        retry=Some(instance),
        retire_existing=Some(_ => fail("retired child was consulted")),
        launch=_ => {
          assert_true(child.owner.child().try_wait() is Some(_))
          services.channel = Some(test_channel(group, services))
        },
        retire=role => services.retire(role),
      )
      assert_eq(services.dhcp.snapshot(), peer)
      assert_true(services.channel is Some(_))
      services.retire(Dns)
    })
  })
}

///|
async test "DNS replacement cannot retry while cleanup leaves a live child" {
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let services = Listeners::new(Lan, option=Some("native"))
      services.attach(group)
      services.dns.start()
      services.dhcp.start()
      let peer = services.dhcp.snapshot()
      let old = test_channel(group, services)
      services.channel = Some(old)
      let (instance, child) = failed_dns_replacement(group, services, retire=_ => {
        fail("cleanup unconfirmed")
      })
      assert_true(child.owner.child().try_wait() is None)
      let mut launched = false
      let rejected = try {
        services.start(
          repair=false,
          retry=Some(instance),
          retire_existing=Some(role => services.retire(role)),
          launch=_ => launched = true,
          retire=role => services.retire(role),
        )
        false
      } catch {
        err if @async.is_being_cancelled() => raise err
        _ => true
      }
      assert_true(rejected)
      assert_false(launched)
      assert_true(child.owner.child().try_wait() is None)
      assert_eq(services.dhcp.snapshot(), peer)
      services.retire(Dns)
      assert_true(child.owner.child().try_wait() is Some(_))
    })
  })
}

///|
async test "an unmatched or missing acknowledgement retires only the DNS child" {
  @async.with_timeout(4000, () => {
    @async.with_task_group(group => {
      let services = Listeners::new(Lan, option=Some("dns"))
      services.attach(group)
      services.dns.start()
      services.dhcp.start()
      let before = services.dhcp.snapshot()
      for fault in ["stale", "wrong pair", "timeout"] {
        let channel = test_channel(
          group,
          services,
          reply=if fault == "timeout" { "" } else { "1" },
        )
        services.channel = Some(channel)
        let sent : Array[Int32] = []
        services.reload_channel(() => Some(channel.owner.child().pid), send=(
          child,
          frame,
        ) => {
          sent.push(child.pid)
          let wrong : @router.Resolvers = {
            primary: Some("192.0.2.53"),
            alternate: None,
          }
          send_reload(
            child,
            match fault {
              "stale" => services.desired.encode(1UL)
              "wrong pair" => wrong.encode(2UL)
              _ => frame
            },
          )
        })
        assert_eq(sent, [channel.owner.child().pid])
        assert_eq(channel.generation, 1UL)
        assert_true(channel.owner.child().wait() is (1 | -9))
        assert_true(services.channel is None)
        assert_eq(services.dhcp.snapshot(), before)
        assert_false(services.writing)
      }
    })
  })
}

///|
async test "exiting a radio session closes its pipes and reaps the foreground worker" {
  @async.with_timeout(3000, () => {
    let services = Listeners::new(Radio, option=Some("dns"))
    let mut child = None
    @async.with_task_group(group => {
      services.attach(group)
      services.dns.start()
      let channel = test_channel(group, services)
      services.channel = Some(channel)
      child = Some(channel.owner.child())
    })
    assert_true(services.channel is None && services.group is None)
    assert_true(child.unwrap().try_wait() is Some(_))
  })
}

///|
async test "stale identities and cancellation cannot reuse an outstanding reload" {
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let services = Listeners::new(Lan, option=Some("dns"))
      services.attach(group)
      services.dns.start()
      let old = test_channel(group, services)
      services.channel = Some(old)
      assert_eq(test_signal_child(old.owner.child().pid, 19), 0)
      let sent : Array[Int32] = []
      services.reload_channel(
        () => {
          services.dns.stop()
          services.dns.start()
          Some(old.owner.child().pid)
        },
        send=(child, frame) => {
          sent.push(child.pid)
          send_reload(child, frame)
        },
      )
      assert_eq(sent, [])
      services.retire(Dns)
      assert_eq(old.owner.child().wait(), -9)
      let current = test_channel(group, services, reply="")
      services.channel = Some(current)
      let checked = @async.Semaphore(1, initial_value=0)
      let task = group.spawn(() => {
        services.reload_channel(() => {
          checked.release()
          Some(current.owner.child().pid)
        })
      })
      checked.acquire()
      task.cancel()
      task.wait() catch {
        @async.WaitedTaskAlreadyCancelled => ()
        err => raise err
      }
      assert_false(services.writing)
      assert_true(services.channel is None)
      assert_true(current.owner.child().try_wait() is Some(_))
    })
  })
}

///|
fn Wired::lan_dns_args(
  self : Wired,
  s : @model.Settings,
  role~ : @service.Role = Dns,
) -> Array[String] raise {
  self.lan_plan(s, role~).arguments(self.services.worker(role))
}

///|
fn Listeners::radio_args(
  self : Listeners,
  role : @service.Role,
) -> Array[String] raise {
  self.radio_plan(role).arguments(self.worker(role))
}

///|
test "native DHCP captures private reservations with its own LAN pool" {
  let board = {
    ..wired_ports(Some("eth1"), Some("eth0")),
    services: Listeners::new(Lan, option=Some("native")),
  }
  let base = alternative_settings()
  let saved = {
    ..base,
    reservations: [{ mac: "02:00:00:00:00:ab", address: base.first, }],
  }
  let expected = @json.to_json(saved.reservations).stringify()
  let plan = board.lan_plan(saved, role=Dhcp)
  saved.reservations.clear()
  let empty = board.lan_plan(saved, role=Dhcp)
  assert_eq(plan.arguments(Dhcpd(Lan)), empty.arguments(Dhcpd(Lan)))
  assert_eq(plan.environment()["OPENLEPUS_RESERVATIONS"], expected)
  assert_eq(empty.environment()["OPENLEPUS_RESERVATIONS"], "[]")
  assert_eq(plan.environment()["OPENLEPUS_LAN"], "eth0")
  assert_false(
    board.lan_plan(base).environment().contains("OPENLEPUS_RESERVATIONS"),
  )
  for wrong in [Daemon::Dhcpd(Radio), Dnsd(Lan), LanDhcp] {
    assert_true((Some(plan.arguments(wrong)) catch { _ => None }) is None)
  }
}

///|
fn DnsOwner::child(self : DnsOwner) -> @process.Process {
  guard self is Child(child) else { abort("expected child") }
  child
}

///|
async test "leased DNS accepts only verified installations and reconciles an ambiguous update" {
  guard @roles.Inbox::channel() is Some(peer) else { fail("socketpair failed") }
  defer peer.close()
  let services = Listeners::new(Lan, option=Some("native"))
  services.dns.start()
  let plan : @roles.DnsPlan = {
    subnet: Lan,
    interface: "eth0",
    address: "10.42.0.1",
    lab: false,
    resolver: FromLease,
    wan: Some("eth1"),
  }
  let empty : @roles.ResolverSnapshot = {
    generation: 3UL,
    pair: { primary: None, alternate: None, },
  }
  let next : @roles.ResolverSnapshot = {
    generation: 4UL,
    pair: { primary: Some("192.0.2.1"), alternate: Some("192.0.2.2"), },
  }
  let fd = peer.sender()
  let pid = 72
  @async.with_timeout(1500, () => {
    assert_true(@roles.NativeMessage::Resolved(1L, pid, empty).send(peer.fd()))
    services.select_dns(fd, Start(plan), identify=() => Some(pid))
    assert_eq(@roles.NativeMessage::receive(peer.fd()), Serve(1L, plan))
    let first = services.channel.unwrap()
    assert_eq(first.generation, 3UL)
    services.desired = next.pair
    assert_true(@roles.NativeMessage::Resolved(2L, pid, next).send(peer.fd()))
    services.select_dns(fd, Update(first), identify=() => Some(pid))
    assert_eq(
      @roles.NativeMessage::receive(peer.fd()),
      InstallDns(2L, 1L, pid, next),
    )
    let second = services.channel.unwrap()
    assert_eq(second.installed, Some(next.pair))
    services.desired = empty.pair
    let removed = { ..empty, generation: 5UL, }
    assert_true(@roles.NativeMessage::Resolved(3L, pid, next).send(peer.fd()))
    let failed = try {
      services.select_dns(fd, Update(second), identify=() => Some(pid))
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_eq(
      @roles.NativeMessage::receive(peer.fd()),
      InstallDns(3L, 2L, pid, removed),
    )
    assert_eq(second.installed, None)
    assert_true(services.needs_readback(second, pid))
    // A stale reply is already queued. The replacement starts at one.
    services.desired = next.pair
    let replacement = { ..next, generation: 2UL, }
    for
      reply in [
        @roles.NativeMessage::Resolved(3L, pid, removed),
        Resolved(4L, pid + 1, { ..empty, generation: 1UL, }),
        Resolved(5L, pid + 1, replacement),
      ] {
      assert_true(reply.send(peer.fd()))
    }
    services.select_dns(fd, Refresh(second), identify=() => Some(pid + 1))
    assert_eq(@roles.NativeMessage::receive(peer.fd()), SnapshotDns(4L))
    assert_eq(
      @roles.NativeMessage::receive(peer.fd()),
      InstallDns(5L, 4L, pid + 1, replacement),
    )
    let restored = services.channel.unwrap()
    assert_eq(restored.generation, 2UL)
    assert_eq(restored.installed, Some(next.pair))
    assert_eq(restored.owner.pid(), pid + 1)
    assert_false(services.needs_readback(restored, pid + 1))
    services.select_dns(fd, Update(second), identify=() => {
      fail("obsolete worker")
    })
    assert_eq(@roles.NativeMessage::receive(peer.fd()), Idle)
  })
}

///|
async test "a DHCP disable must observe the current generation with no remaining worker" {
  let services = Listeners::new(Lan, option=Some("native"))
  guard @roles.Inbox::channel() is Some(channel) else { fail("socketpair") }
  defer channel.close()
  let fd = channel.sender()
  services.dns_generation = 5L
  fn queue(reply : @roles.NativeMessage) -> Unit raise {
    assert_true(reply.send(channel.fd()))
  }
  @async.with_timeout(2000, () => {
    queue(Observed(1L, 72))
    let busy = try {
      services.select_dhcp(fd, None)
      false
    } catch {
      _ => true
    }
    assert_true(busy)
    assert_eq(@roles.NativeMessage::receive(channel.fd()), Disable(1L))
    queue(Observed(3L, 0))
    let future = try {
      services.select_dhcp(fd, None)
      false
    } catch {
      _ => true
    }
    assert_true(future)
    assert_eq(@roles.NativeMessage::receive(channel.fd()), Disable(2L))
    queue(Endpoint(1L, Https, Ready(0)))
    queue(DisableDns(5L))
    queue(Observed(2L, 72))
    queue(Observed(3L, 0))
    services.select_dhcp(fd, None)
    assert_eq(@roles.NativeMessage::receive(channel.fd()), Disable(3L))
    assert_eq(@roles.NativeMessage::receive(fd), Idle)
    assert_eq(services.dns_generation, 5L)
  })
}
