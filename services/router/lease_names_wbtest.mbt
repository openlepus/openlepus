///|
let lease_args : String = [
  "--pid-file=/run/dhcp.pid", "eth0", "10.42.0.1", "255.255.255.0", "10.42.0.100",
  "10.42.0.150", "",
].join("\u0000")

///|
let dnsmasq_args : String = [
  "/usr/sbin/dnsmasq", "--pid-file=/run/dhcp.pid", "--interface=eth0", "--dhcp-leasefile=/run/leases",
  "--port=0", "--dhcp-option=3,10.42.0.1", "--dhcp-range=10.42.0.100,10.42.0.150,255.255.255.0,1h",
  "",
].join("\u0000")

///|
test "name authorization matches the active pool, provider, wired link and multi-call role" {
  let settings = @model.Settings::initial()
  let native = LeaseSource(Some("native"))
  let reference = LeaseSource(Some("dns"))
  for
    command in [
      "/sbin/lepus\u0000dhcpd\u0000" + lease_args,
      "/sbin/dhcpd\u0000" + lease_args,
      "/usr/sbin/lepus-dhcpd\u0000" + lease_args,
      dnsmasq_args,
    ] {
    let source = if command == dnsmasq_args { reference } else { native }
    assert_true(source.matches_worker(command, settings))
    let board = command.replace_all(old="eth0", new="lan0")
    assert_eq(
      source.matches_worker(board, settings, uplink=Some("wan")),
      command != dnsmasq_args,
    )
    assert_false(source.matches_worker(board, settings, uplink=Some("eth1")))
    assert_false(source.matches_worker(command, settings, uplink=Some("wan")))
    assert_false(
      source.matches_worker(command, { ..settings, lan_prefix: 23, }),
    )
    assert_false(
      source.matches_worker(command, { ..settings, last: "10.42.0.140", }),
    )
    assert_false(
      source.matches_worker(
        command.replace_all(old="eth0", new="wlan0"),
        settings,
      ),
    )
    assert_false(
      source.matches_worker(
        command.replace_all(old="dhcp.pid", new="dns.pid"),
        settings,
      ),
    )
  }
  assert_false(native.matches_worker(dnsmasq_args, settings))
  assert_false(
    reference.matches_worker(
      "/usr/sbin/lepus-dhcpd\u0000" + lease_args,
      settings,
    ),
  )
  assert_false(
    native.matches_worker("/sbin/lepus\u0000dnsd\u0000" + lease_args, settings),
  )
}

///|
async test "DNS bounds records separately from the number of clients" {
  let root = @fs.tmpdir(prefix="lease-bounds")
  defer @fs.remove(root, recursive=true)
  let path = root + "/leases"
  let source = LeaseSource(Some("native"))
  let pool = "#pool 0 1 0 0 3 4\n"
  let hold = "#held 10.42.0.2 10\n"
  let client = PEER + " * * 20\n"
  let full = pool + hold.repeat(12287) + client
  replace(path, full)
  assert_eq(source.name_table(path).0.length(), 1)
  for invalid in [full + hold, pool + client + client] {
    replace(path, invalid)
    try source.name_table(path) catch {
      _ => ()
    } noraise {
      _ => fail("oversized or ambiguous lease table enabled name lookup")
    }
  }
}

///|
async test "idle DNS checks ownership every tick and refreshes the full table every fifth second" {
  let root = @fs.tmpdir(prefix="names-idle")
  defer @fs.remove(root, recursive=true)
  let state = State(root, profile=Some("dns"))
  let owner = owner_of(@fs.read_text("/proc/self/stat")).unwrap()
  let settings = @model.Settings::initial()
  state.publish(
    Wired(
      settings,
      uplink=settings.initial_uplink(),
      deadline=0,
      trial_id=None,
      setup_lan=None,
    ),
  )
  replace(root + "/dhcp.pid", owner.pid.to_string())
  replace(state.path(Leases), PEER + " *\n")
  state.leases.listening(true)
  let mut reads = 0
  let mut seen = None
  for tick in 0..<60 {
    let now = tick.to_uint64()
    let table = state.current_leases(now, names=true)
    if seen != Some(table.revision) {
      reads += 1
      seen = Some(table.revision)
      assert_eq(table.at, now)
    }
    // The test process can stand in for a live PID on a cache hit.
    // Spoof its start time for a second read on the same tick.
    assert_true(state.wired_leases(now, seen) is None)
    let retired = { ..owner, started: owner.started + 1UL, }
    state.leases.current = Some({ ..table, owner: Some(retired), })
    try state.wired_leases(now, seen) catch {
      _ => ()
    } noraise {
      _ => fail("accepted a retired owner")
    }
    state.leases.current = Some(table)
  }
  assert_eq(reads, 12)
  // An explicit hint forces a new read before the next scheduled refresh.
  state.leases.invalidate()
  assert_eq(state.current_leases(59UL, names=true).at, 59UL)
}

///|
async test "a DNS observer requires a current worker and a complete provider snapshot after replacement" {
  let owner = owner_of(@fs.read_text("/proc/self/stat")).unwrap()
  let settings = @model.Settings::initial()
  for
    (profile, command, body) in [
      ("dns", dnsmasq_args, PEER + " *\n"),
      (
        "native",
        "/usr/sbin/lepus-dhcpd\u0000" + lease_args,
        "#pool 0 1 0 0 50 51\n" + PEER + " * * 20\n",
      ),
    ] {
    let root = @fs.tmpdir(prefix="names-source")
    defer @fs.remove(root, recursive=true)
    let state = State(root, profile=Some(profile))
    let source = state.leases
    let path = state.path(Leases)
    state.publish(
      Wired(
        settings,
        uplink=settings.initial_uplink(),
        deadline=0,
        trial_id=None,
        setup_lan=None,
      ),
    )
    replace(root + "/dhcp.pid", owner.pid.to_string())
    replace(state.path(LeaseStorage), "ready\n")
    replace(path, body)
    source.listening(true)
    let display = state.current_leases(10UL)
    let table = state.current_leases(10UL, names=true)
    assert_true(table.revision > display.revision)
    let view = source.view(table, settings, command, 120UL)
    assert_eq(view.sampled_at, 10UL)
    assert_eq(view.valid_until, 16UL)
    assert_eq(view.rows.length(), 1)
    assert_eq(view.rows[0].name, "peer")
    assert_eq(
      view.rows[0].lifetime(Some(120UL)),
      Remaining(if source.native { 10UL } else { 3UL }),
    )
    assert_true(state.wired_leases(11UL, Some(table.revision)) is None)
    // A recycled PID can retain a pidfile and run the same executable.
    // A cache hit must still compare the start time with the live owner.
    let retired = { ..owner, started: owner.started + 1UL, }
    source.current = Some({ ..table, owner: Some(retired), })
    try state.wired_leases(11UL, Some(table.revision)) catch {
      _ => ()
    } noraise {
      _ => fail("recycled PID accepted")
    }
    source.current = Some(table)
    // The test process is not a DHCP daemon, even with a current PID file.
    try state.wired_leases(11UL, None) catch {
      _ => ()
    } noraise {
      _ => fail("foreign owner accepted")
    }
    if source.native {
      for storage in [@model.Loading, ReadOnly, Invalid, Failed] {
        try
          source.view(
            { ..table, storage: Some(storage), },
            settings,
            command,
            120UL,
          )
        catch {
          _ => ()
        } noraise {
          _ => fail("passive or unavailable table accepted")
        }
      }
    }
    // Simulate a missed PID notification. The management copy remains
    // readable, but a name consumer must withdraw even an unchanged row.
    @fs.remove(root + "/dhcp.pid")
    try state.wired_leases(11UL, Some(table.revision)) catch {
      _ => ()
    } noraise {
      _ => fail("retired owner accepted")
    }
    assert_eq(state.current_leases(11UL).rows.length(), 1)
    replace(root + "/dhcp.pid", owner.pid.to_string())
    let replacement = state.current_leases(12UL, names=true)
    assert_true(replacement.instance.epoch > table.instance.epoch)
    for
      malformed in [
        PEER + "\n",
        body.trim().to_owned(),
        "#invalid\n",
        body + body,
      ] {
      replace(path, malformed)
      try state.current_leases(13UL, names=true) catch {
        _ => ()
      } noraise {
        _ => fail("partial lease table accepted")
      }
    }
  }
}

///|
async test "a supervised DHCP lease needs a matching recovery report from the live instance" {
  let settings = @model.Settings::initial()
  let owner = owner_of(@fs.read_text("/proc/self/stat")).unwrap()
  let report = recovered_pool(
      interface="eth0",
      address=settings.lan,
      mask=settings.port(Lan).netmask(),
      first=settings.first,
      last=settings.last,
    ) +
    "\n"
  let command = "/sbin/lepus\u0000dhcpd\u0000"
  let source = LeaseSource(Some("native"))
  let pool = recovered_binding(report, owner).unwrap()
  assert_true(
    source.matches_worker(
      command,
      settings,
      uplink=Some("eth1"),
      recovered=Some(pool),
    ),
  )
  assert_false(source.matches_worker(command, settings, uplink=Some("eth1")))
  assert_false(
    source.matches_worker(
      command,
      settings,
      uplink=Some("eth0"),
      recovered=Some(pool),
    ),
  )
  for
    stale in [
      { ..pool, interface: "wlan0", },
      { ..pool, address: "10.42.0.2", },
      { ..pool, mask: "255.255.0.0", },
      { ..pool, first: "10.42.0.21", },
      { ..pool, last: "10.42.0.151", },
    ] {
    assert_false(
      source.matches_worker(
        command,
        settings,
        uplink=Some("eth1"),
        recovered=Some(stale),
      ),
    )
  }
  assert_true(
    recovered_binding(report, { ..owner, started: owner.started + 1UL, })
    is None,
  )
  assert_true(
    recovered_binding(report, { ..owner, pid: owner.pid + 1, }) is None,
  )
  assert_true(recovered_binding("ready\n", owner) is None)
}

///|
test "lease observation keeps a refresh opportunity before the name grant expires" {
  // An event just before a second boundary and a little I/O per poll
  // must not skip from age four directly to the expiry at age six.
  let mut ms = 10980L
  for tick in 0..<5 {
    let wait = lease_poll_delay(ms)
    ms += wait.to_int64() + 4L
    assert_eq(ms / 1000L, 11L + tick.to_int64())
  }
}

///|
async test "the DNS lease watcher withdraws stale names without a live owner" {
  let root = @fs.tmpdir(prefix="dns-owner")
  defer @fs.remove(root, recursive=true)
  let state = State(root, profile=Some("dhcp"))
  replace(state.path(Leases), PEER + " *\n")
  let cached = state.current_leases(10UL)
  assert_eq(cached.rows.length(), 1)
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let events : @async.Queue[WiredLeaseEvent] = @async.Queue(kind=Unbounded)
      group.spawn_bg(no_wait=true, () => {
        state.watch_wired_leases(event => ignore(try! events.try_put(event)))
      })
      for ;; {
        match events.get() {
          Refreshing => continue
          Current(_) => fail("a cached lease has no live owner")
          Unavailable => break
        }
      }
      assert_true(state.leases.current is None)
    })
  })
}
