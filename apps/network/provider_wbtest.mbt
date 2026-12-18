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
/// The child accepts only a complete line and counts acknowledgements in
/// its exit code. No guest identity, PID file or network access is needed.
async fn test_channel(
  group : @async.TaskGroup,
  services : Listeners,
  reply~ : String = "1",
) -> DnsChannel {
  let script =
    #|printf 1
    #|count=0
    #|while IFS= read -r command; do
    #|  [ "$command" = reload ] || exit 33
    #|  count=$((count+1))
    #|  printf '%s' "$1"
    #|done
    #|exit "$count"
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
    process,
    instance: @service.capture(services.dns),
    lease: true,
    generation: 1UL,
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
      let pid = channel.process.pid
      services.channel = Some({ ..channel, lease: false, })
      services.reload_channel(() => fail("static source consulted"))
      assert_eq(channel.generation, 1UL)
      services.channel = Some(channel)
      services.reload_channel(() => Some(pid))
      assert_eq(channel.generation, 2UL)
      assert_true(services.current(channel))
      services.dns.stop()
      services.dns.start()
      services.reload_channel(() => fail("retired source consulted"))
      services.retire(Dns)
      assert_eq(channel.process.wait(), 1)
      let next = test_channel(group, services)
      services.channel = Some(next)
      services.reload_channel(() => Some(pid))
      assert_true(services.channel is None)
      assert_eq(next.process.wait(), 0)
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
      for reply in ["0", ""] {
        let channel = test_channel(group, services, reply~)
        services.channel = Some(channel)
        services.reload_channel(() => Some(channel.process.pid))
        assert_eq(channel.process.wait(), 1)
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
      child = Some(channel.process)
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
      services.reload_channel(() => {
        services.dns.stop()
        services.dns.start()
        Some(old.process.pid)
      })
      services.retire(Dns)
      assert_eq(old.process.wait(), 0)
      let current = test_channel(group, services, reply="")
      services.channel = Some(current)
      let checked = @async.Semaphore(1, initial_value=0)
      let task = group.spawn(() => {
        services.reload_channel(() => {
          checked.release()
          Some(current.process.pid)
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
      assert_true(current.process.try_wait() is Some(_))
    })
  })
}
