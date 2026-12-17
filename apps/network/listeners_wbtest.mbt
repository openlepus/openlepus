///|
test "combined subnets keep a single worker, command and lease file" {
  for option in [None, Some("combined"), Some("other"), Some("SPLIT")] {
    assert_eq(service_layout(option~), Combined)
  }
  assert_eq(service_layout(option=Some("split")), Split)
  assert_eq(service_layout(option=Some("dhcp")), Split)
  assert_true(daemon(Lan, Dhcp, Split, option=Some("dhcp")) is NativeDhcp(Lan))
  assert_true(daemon(Lan, Dns, Split, option=Some("dhcp")) is LanDns)
  assert_true(
    daemon(Radio, Dhcp, Split, option=Some("dhcp")) is NativeDhcp(Radio),
  )
  let board = {
    ..wired_ports(Some("eth1"), Some("eth0")),
    services: Listeners::new(Lan, layout=Combined),
  }
  let radio = Listeners::new(Radio, layout=Combined)
  for services in [board.services, radio] {
    assert_eq(services.workers(), [Dns])
    assert_eq(services.worker(Dhcp).pidfile(), services.worker(Dns).pidfile())
  }
  let settings = alternative_settings()
  let args = board.lan_dns_args(settings)
  assert_eq(args, board.lan_dns_args(settings, role=Dhcp))
  assert_eq(args, [
    "-C", "/dev/null", "--no-resolv", "--no-hosts", "--txt-record=ready.openlepus.test,wired",
    "--interface=eth0", "--bind-interfaces", "--user=nobody", "--group=nobody", "--server=203.0.113.53@eth1",
    "--dhcp-range=172.22.8.240,172.22.8.249,255.255.254.0,1h", "--dhcp-option=3,172.22.9.1",
    "--dhcp-option=6,172.22.9.1", "--dhcp-leasefile=/run/leases", "--pid-file=/run/dns.pid",
    "--log-facility=-",
  ])
  let wlan = radio.radio_args(Dns)
  assert_eq(wlan, radio.radio_args(Dhcp))
  assert_true(wlan.contains("--pid-file=/run/wlan.pid"))
  assert_true(wlan.contains("--dhcp-leasefile=/run/wlan.leases"))
  assert_true(wlan.contains("--except-interface=lo"))
}

///|
test "DNS-only dnsmasq cannot serve or publish leases from either native pool" {
  let radio = Listeners::new(Radio, option=Some("dhcp"))
  let lab = {
    ..lab_ports("eth0", "eth1"),
    services: Listeners::new(Lan, option=Some("dhcp")),
  }
  let wired = lab.lan_dns_args(alternative_settings())
  let wireless = radio.radio_args(Dns)
  for args in [wired, wireless] {
    assert_false(args.any(arg => arg.has_prefix("--dhcp-")))
    assert_false(args.any(arg => arg.contains("leases")))
  }
  assert_true(wired.contains("--interface=eth1"))
  assert_true(wireless.contains("--interface=wlan0"))
  assert_false(wireless.any(arg => arg.has_prefix("--server")))
}

///|
test "fallback retains confirmed reservations only on the wired DHCP role" {
  let base = alternative_settings()
  let preserved = {
    ..base,
    reservations: [{ mac: "02:00:00:00:00:ab", address: base.first, }],
  }
  let host = "--dhcp-host=02:00:00:00:00:ab," + base.first
  for layout in [@service.Layout::Combined, Split] {
    let lab = {
      ..lab_ports("eth0", "eth1"),
      services: Listeners::new(Lan, layout~),
    }
    assert_true(lab.lan_dns_args(preserved, role=Dhcp).contains(host))
    assert_eq(
      lab.lan_dns_args(preserved, role=Dns).contains(host),
      layout == Combined,
    )
    assert_false(lab.lan_dns_args(base, role=Dhcp).contains(host))
    assert_false(Listeners::new(Radio, layout~).radio_args(Dhcp).contains(host))
  }
}

///|
test "split roles bind only their own ports, records and lease files" {
  let radio = Listeners::new(Radio, layout=Split)
  let lab = {
    ..lab_ports("eth0", "eth1"),
    services: Listeners::new(Lan, layout=Split),
  }
  let fixed = alternative_settings()
  let leased = { ..fixed, wan_mode: Dhcp, }
  let radio_dns = radio.radio_args(Dns)
  let dns = lab.lan_dns_args(fixed)
  let dynamic = lab.lan_dns_args(leased)
  let dhcp = lab.lan_dns_args(fixed, role=Dhcp)
  let wlan = radio.radio_args(Dhcp)
  assert_eq(dhcp, lab.lan_dns_args(leased, role=Dhcp))
  for args in [dns, dynamic, radio_dns] {
    assert_false(args.any(a => a.has_prefix("--dhcp-")))
    assert_false(args.contains("--port=0"))
    assert_true(args.contains("--host-record=origin.test,192.0.2.1"))
    assert_true(args.any(a => a.has_prefix("--txt-record=")))
  }
  for args in [dhcp, wlan] {
    assert_true(args.contains("--port=0"))
    assert_false(args.any(a => a.has_prefix("--server")))
    assert_false(args.any(a => a.has_prefix("--txt-record=")))
    assert_false(args.any(a => a.has_prefix("--host-record=")))
    assert_false(args.any(a => a.has_prefix("--local=")))
    assert_true(args.any(a => a.has_prefix("--dhcp-range=")))
  }
  assert_true(dns.contains("--server=203.0.113.53@eth0"))
  assert_true(dynamic.contains("--servers-file=/run/wan.servers"))
  assert_false(radio_dns.any(a => a.has_prefix("--server")))
  assert_true(dns.contains("--pid-file=/run/dns.pid"))
  assert_true(radio_dns.contains("--pid-file=/run/wlan.pid"))
  assert_true(dhcp.contains("--pid-file=/run/dhcp.pid"))
  assert_true(wlan.contains("--pid-file=/run/wlan-dhcp.pid"))
  assert_true(wlan.contains("--except-interface=lo"))
  assert_true(dhcp.contains("--dhcp-leasefile=/run/leases"))
  assert_true(wlan.contains("--dhcp-leasefile=/run/wlan.leases"))
  assert_true(dhcp.contains("--dhcp-option=6,172.22.9.1"))
  assert_true(wlan.contains("--dhcp-option=6,10.43.0.1"))
}

///|
async test "a split repair replaces only the missing worker and verifies both" {
  for subnet in [@service.Lan, @service.Radio] {
    let pair = Listeners::new(subnet, layout=Split)
    let launches = []
    async fn start(repair : Bool) -> Unit {
      pair.start(repair~, launch=role => launches.push(role), retire=_ => {
        fail("unexpected stop")
      })
    }
    start(false)
    let first = @service.capture(pair.dns)
    let second = @service.capture(pair.dhcp)
    assert_eq(pair.sample(() => (Ready, Drifted)), Drifted)
    start(true)
    assert_eq(launches, [Dns, Dhcp, Dhcp])
    assert_eq(@service.capture(pair.dns), first)
    assert_false(@service.observe(pair.dhcp, second, Some(Ready)))
    let replacement = @service.capture(pair.dhcp)
    assert_eq(pair.sample(() => (Drifted, Ready)), Drifted)
    start(true)
    assert_eq(launches, [Dns, Dhcp, Dhcp, Dns])
    assert_eq(@service.capture(pair.dhcp), replacement)
    assert_false(@service.observe(pair.dns, first, Some(Ready)))
    assert_eq(pair.sample(() => (TimedOut, Ready)), TimedOut)
    start(true)
    assert_eq(pair.sample(() => (Ready, Unknown)), Unknown)
    start(true)
    assert_eq(pair.sample(() => (Ready, Ready)), Ready)
    start(true)
    assert_eq(launches.length(), 4)
  }
}

///|
async test "a shared worker requires DNS refusal and process absence before repair" {
  let services = Listeners::new(Lan, layout=Combined)
  let launches = []
  async fn start(repair : Bool) -> Unit {
    services.start(repair~, launch=role => launches.push(role), retire=_ => {
      fail("unexpected stop")
    })
  }
  start(false)
  let dhcp = @service.capture(services.dhcp)
  assert_eq(services.sample(() => (Unknown, Drifted)), Unknown)
  start(true)
  assert_eq(launches, [Dns])
  assert_eq(services.sample(() => (Drifted, Drifted)), Drifted)
  start(true)
  assert_eq(launches, [Dns, Dns])
  assert_false(@service.observe(services.dhcp, dhcp, Some(Ready)))
}

///|
async test "late and cancelled observations cannot overwrite a new instance" {
  let services = Listeners::new(Lan, layout=Split)
  services.dns.start()
  services.dhcp.start()
  let count = 32
  let waiting = @async.Semaphore(count, initial_value=0)
  let release = @async.Semaphore(count, initial_value=0)
  @async.with_timeout(2000, () => {
    // A cancellation without a replacement must also leave the next
    // observation untouched, even if a protected callback completes.
    @async.with_task_group(group => {
      let task = group.spawn(() => {
        services.sample(() => {
          waiting.release()
          @async.protect_from_cancel(() => release.acquire())
          (Drifted, Drifted)
        })
      })
      waiting.acquire()
      task.cancel()
      release.release()
    })
    assert_eq(services.dns.snapshot().value, None)
    assert_eq(services.dhcp.snapshot().value, None)
    @async.with_task_group(group => {
      let tasks = []
      for _ in 0..<count {
        tasks.push(
          group.spawn(() => {
            services.sample(() => {
              waiting.release()
              @async.protect_from_cancel(() => release.acquire())
              (Drifted, Drifted)
            })
          }),
        )
      }
      for _ in 0..<count {
        waiting.acquire()
      }
      for i in 0..<(count / 2) {
        tasks[i].cancel()
      }
      services.dhcp.stop()
      services.dhcp.start()
      assert_eq(services.sample(() => (Ready, Ready)), Ready)
      for _ in 0..<count {
        release.release()
      }
      for i in (count / 2)..<count {
        assert_eq(tasks[i].wait(), Unknown)
      }
    })
  })
  for runtime in [services.dns, services.dhcp] {
    assert_eq(runtime.snapshot().value, Some(Ready))
    assert_eq(runtime.snapshot().metrics.published, 1UL)
  }
}

///|
async test "cancellation joins the in-flight launcher and retires the whole attempted batch" {
  let pair = Listeners::new(Radio, layout=Split)
  let starting = @async.Semaphore(1, initial_value=0)
  let release = @async.Semaphore(1, initial_value=0)
  let retired = []
  let mut joined = false
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let task = group.spawn(() => {
        pair.start(
          repair=false,
          launch=role => {
            if role == Dhcp {
              starting.release()
              release.acquire()
              joined = true
            }
          },
          retire=role => {
            assert_true(joined)
            retired.push(role)
          },
        )
      })
      starting.acquire()
      let duplicate = try {
        pair.start(repair=false, launch=_ => (), retire=_ => ())
        true
      } catch {
        err if @async.is_being_cancelled() => raise err
        _ => false
      }
      assert_false(duplicate)
      assert_eq(pair.sample(() => (Ready, Ready)), Unknown)
      task.cancel()
      release.release()
    })
  })
  assert_true(joined)
  assert_true(retired.contains(Dns) && retired.contains(Dhcp))
  assert_eq(retired.length(), 2)
  assert_eq(pair.dns.snapshot().event, Stopped)
  assert_eq(pair.dhcp.snapshot().event, Stopped)
}

///|
async test "a failed second launch retires both attempts despite a cleanup error" {
  let pair = Listeners::new(Lan, layout=Split)
  let retired = []
  let failed = try {
    pair.start(
      repair=false,
      launch=role => if role == Dhcp { fail("second worker failed") },
      retire=role => {
        retired.push(role)
        if role == Dns {
          fail("unverified stop")
        }
      },
    )
    false
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => true
  }
  assert_true(failed)
  assert_true(retired.contains(Dns) && retired.contains(Dhcp))
  assert_eq(retired.length(), 2)
  assert_eq(pair.dns.snapshot().event, Stopped)
  assert_eq(pair.dhcp.snapshot().event, Stopped)
}

///|
async test "a failed DHCP repair invalidates its attempt and leaves DNS untouched" {
  let pair = Listeners::new(Lan, layout=Split)
  pair.dns.start()
  pair.dhcp.start()
  assert_eq(pair.sample(() => (Ready, Drifted)), Drifted)
  let dns = pair.dns.snapshot()
  let retired = []
  let mut attempted = @service.capture(pair.dhcp)
  let failed = try {
    pair.start(
      repair=true,
      launch=_ => {
        attempted = @service.capture(pair.dhcp)
        fail("provider failed")
      },
      retire=role => retired.push(role),
    )
    false
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => true
  }
  assert_true(failed)
  assert_eq(retired, [Dhcp])
  assert_eq(pair.dns.snapshot(), dns)
  assert_false(@service.observe(pair.dhcp, attempted, Some(Ready)))
  assert_eq(pair.dhcp.snapshot().event, Failed)
  assert_eq(pair.sample(() => (Ready, Drifted)), Drifted)
  let started = []
  pair.start(repair=true, launch=role => started.push(role), retire=_ => {
    fail("unexpected stop")
  })
  assert_eq(started, [Dhcp])
  assert_eq(pair.sample(() => (Ready, Ready)), Ready)
}
