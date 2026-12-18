///|
fn wan_environment() -> Map[String, String] {
  let env = {
    "interface": "eth1",
    "ip": "192.0.2.40",
    "subnet": "255.255.255.0",
    "router": "192.0.2.1 192.0.2.2",
    "dns": "203.0.113.53 203.0.113.54",
    "lease": "60",
  }
  env[WAN_CLIENT_ID] = wan_client_id("02:00:00:00:01:ab")
  env[WAN_INTERFACE] = "eth1"
  env
}

///|
test "option 42 survives quiet ticks and is revoked with its lease" {
  let env = wan_environment()
  env["ntpsrv"] = "192.0.2.123"
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let event = lease_event("bound", key => env.get(key), 10UL)
  let (bound, _, _) = lease_transition(
    settings,
    settings.initial_uplink(),
    event,
    11UL,
    None,
  )
  let servers = lease_ntp(event, bound, None)
  assert_eq(servers, Some("192.0.2.123"))
  let (quiet, _, _) = lease_transition(settings, bound, None, 12UL, None)
  assert_eq(lease_ntp(None, quiet, servers), servers)
  let (expired, _, _) = lease_transition(settings, bound, None, 71UL, None)
  assert_eq(lease_ntp(None, expired, servers), None)
  env.remove("ntpsrv")
  let renewed = lease_event("renew", key => env.get(key), 12UL)
  assert_eq(lease_ntp(renewed, quiet, servers), None)
  assert_eq(lease_ntp(Some(Nak), quiet.lost(), servers), None)
}

///|
test "a switch WAN callback requires the exact board port mapping" {
  let env = wan_environment()
  env[WAN_INTERFACE] = "wan"
  env["interface"] = "wan"
  let callback = () => lease_event("bound", key => env.get(key), 1UL)
  env["OPENLEPUS_WAN"] = "wan"
  assert_true(callback() is None)
  env["OPENLEPUS_LAN"] = "eth0"
  assert_true(callback() is None)
  env["OPENLEPUS_LAN"] = "lan0"
  assert_true(callback() is Some(Ack(_, ..)))
  env["OPENLEPUS_WAN"] = "eth1"
  assert_true(callback() is None)
}

///|
test "the WAN process and callback identity exclude peer clients and a different identifier" {
  let env = wan_environment()
  assert_eq(env[WAN_CLIENT_ID], "010200000001ab")
  let args = wan_args("eth1", "/network")
  assert_true(
    previous_client("/bin/busybox\u0000" + args.join("\u0000") + "\u0000"),
  )
  assert_false(
    previous_client("/bin/busybox\u0000udhcpc\u0000-i\u0000eth1\u0000-q\u0000"),
  )
  assert_false(
    previous_client(
      "/bin/busybox\u0000udhcpc\u0000-f\u0000-p\u0000/run/other.pid\u0000",
    ),
  )
  assert_false(
    args.contains("-q") || args.contains("-C") || args.contains("121"),
  )
  assert_true(
    lease_event("bound", key => env.get(key), 1UL) is Some(Ack(_, ..)),
  )
  env["opt61"] = "010200000001AB"
  assert_true(
    lease_event("renew", key => env.get(key), 1UL) is Some(Ack(_, ..)),
  )
  env["opt61"] = "010200000001AC"
  assert_true(lease_event("renew", key => env.get(key), 1UL) is None)
  assert_true(lease_event("nak", key => env.get(key), 1UL) is None)
  env.remove("opt61")
  env["interface"] = "wlan1"
  assert_true(lease_event("bound", key => env.get(key), 1UL) is None)
  env["interface"] = "eth1"
  env.remove(WAN_CLIENT_ID)
  assert_true(lease_event("renew", key => env.get(key), 1UL) is None)
}

///|
test "one process owns each pipe and its late ACK cannot reach a successor or static plan" {
  let fixed = @model.Settings::initial()
  let settings = { ..fixed, wan_mode: Dhcp, }
  let waiting = settings.initial_uplink()
  let previous : LeaseInbox = { pending: None, }
  let active : LeaseInbox = { pending: None, }
  let env = wan_environment()
  guard lease_event("bound", key => env.get(key), 10UL) is Some(event) else {
    fail("expected lease")
  }
  previous.receive(WAN_NOTICE + @json.to_json(event).stringify())
  active.receive("udhcpc: lease of 192.0.2.40 obtained")
  active.receive(WAN_NOTICE + "{")
  assert_true(active.take() is None)
  assert_eq(
    lease_transition(fixed, fixed.initial_uplink(), previous.take(), 11UL, None),
    (fixed.initial_uplink(), None, false),
  )
  active.receive(WAN_NOTICE + @json.to_json(event).stringify())
  previous.receive(WAN_NOTICE + @json.to_json(LeaseEvent::Nak).stringify())
  let (link, alternate, restart) = lease_transition(
    settings,
    waiting,
    active.take(),
    11UL,
    None,
  )
  assert_true(active.take() is None && !restart)
  assert_eq(link.address, Some({ address: "192.0.2.40", prefix: 24, }))
  assert_eq(link.gateway, Some("192.0.2.1"))
  assert_eq(link.resolver, Some("203.0.113.53"))
  assert_eq(alternate, Some("203.0.113.54"))
  assert_eq(link.expires_at, Some(70UL))
  assert_eq(
    lease_transition(settings, waiting, Some(event), 70UL, None),
    (waiting, None, true),
  )
}

///|
test "renewal, rebind, NAK and expiry select one complete WAN record" {
  let s = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let env = wan_environment()
  fn notice(action : String, now : UInt64) -> LeaseEvent? {
    lease_event(action, key => env.get(key), now)
  }
  let (first, _, _) = lease_transition(
    s,
    s.initial_uplink(),
    notice("bound", 10UL),
    11UL,
    None,
  )
  let (renewed, backup, _) = lease_transition(
    s,
    first,
    notice("renew", 40UL),
    41UL,
    None,
  )
  assert_eq(renewed, { ..first, expires_at: Some(100UL), })
  for action in ["deconfig", "leasefail"] {
    assert_eq(
      lease_transition(
        s,
        renewed,
        notice(action, 90UL),
        99UL,
        None,
        previous=backup,
      ),
      (renewed, backup, false),
    )
  }
  assert_eq(
    lease_transition(s, renewed, None, 100UL, None, previous=backup),
    (renewed.lost(), None, true),
  )
  let (nak, revoked, restart) = lease_transition(
    s,
    renewed,
    notice("nak", 50UL),
    51UL,
    None,
    previous=backup,
  )
  assert_eq(revoked, None)
  assert_false(restart)
  assert_eq(nak.state, Expired)
  assert_eq(
    (nak.address, nak.gateway, nak.resolver, nak.expires_at),
    (None, None, None, None),
  )
  env["ip"] = "198.51.100.60"
  env["subnet"] = "255.255.255.128"
  env["router"] = "198.51.100.1"
  env["dns"] = "203.0.113.54"
  let (second, _, _) = lease_transition(
    s,
    renewed,
    notice("renew", 72UL),
    73UL,
    None,
  )
  assert_eq(second.address, Some({ address: "198.51.100.60", prefix: 25, }))
  assert_eq(second.gateway, Some("198.51.100.1"))
  assert_eq(second.resolver, Some("203.0.113.54"))
  assert_eq(
    lease_transition(s, nak, notice("bound", 72UL), 73UL, None),
    (second, None, false),
  )
  for
    (key, bad) in [
      ("ip", "10.42.0.7"),
      ("router", "192.0.2.1"),
      ("dns", "10.42.0.8"),
      ("subnet", "255.255.0.255"),
      ("lease", "0"),
      ("lease", "4294967296"),
      ("lease", "-1"),
      ("lease", "6_0"),
      ("dns", ""),
    ] {
    let saved = env[key]
    env[key] = bad
    assert_eq(
      lease_transition(s, second, notice("renew", 80UL), 81UL, None),
      (second.lost(), None, true),
    )
    env[key] = saved
  }
}

///|
test "the leased DNS adapter and renewal rule exist only in dynamic mode" {
  let wired = wired_ports(Some("eth1"), Some("eth0"))
  let fixed = @model.Settings::initial()
  let leased = { ..fixed, wan_mode: Dhcp, }
  let args = wired.lan_dns_args(leased)
  assert_true(args.contains("--servers-file=" + WAN_SERVERS))
  assert_false(args.any(arg => arg.has_prefix("--server=")))
  assert_true(
    wired
    .lan_dns_args(leased, role=Dhcp)
    .contains("--dhcp-option=6," + leased.lan),
  )
  assert_false(
    wired.lan_dns_args(fixed).contains("--servers-file=" + WAN_SERVERS),
  )
  let rule = "iifname \"eth1\" udp sport 67 udp dport 68 accept"
  assert_true(wired.rules(leased).contains(rule))
  assert_false(wired.rules(fixed).contains(rule))
}

///|
test "an unusable lease requires new discovery with a bounded retry rate" {
  let s = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let waiting = s.initial_uplink()
  let retry = Discovery::ready()
  let env = wan_environment()
  env.remove("dns")
  let mut now = 100L
  for delay in [2000L, 4000L, 8000L, 16000L, 32000L, 60000L, 60000L] {
    let reply = lease_event("bound", key => env.get(key), 1UL)
    assert_eq(
      lease_transition(s, waiting, reply, 2UL, None),
      (waiting, None, true),
    )
    retry.backoff(now)
    assert_eq(retry.retry_at, now + delay)
    now = retry.retry_at
    env["dns"] = "203.0.113.53"
    env["router"] = "198.51.100.1"
  }
}

///|
async test "a retired callback pipe cannot replace a successor's ACK on any controller path" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  for script in ["/network", "/sbin/lepus-network", "/sbin/lepus-net"] {
    let args = wan_args("eth1", script)
    assert_true(args is [_, _, _, _, _, _, "-s", path, ..] && path == script)
  }
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      // Use local pipes only. Both producers share the same executable.
      async fn session() -> WanSession {
        let child = @process.spawn(
          group,
          "/bin/cat",
          [],
          stdin=FeedFromParent,
          stdout=Collect,
        )
        WanSession::new(group, child)
      }
      async fn emit(target : WanSession, event : LeaseEvent) -> Unit {
        let body = WAN_NOTICE + @json.to_json(event).stringify() + "\n"
        target.process.stdin.text.write(body)
        target.process.stdin.close()
        target.reader.wait()
        assert_eq(target.process.wait(), 0)
      }
      let retired = session()
      let successor = session()
      let env = wan_environment()
      guard lease_event("bound", key => env.get(key), 10UL) is Some(event) else {
        fail("missing new lease")
      }
      emit(successor, event)
      emit(retired, Nak)
      assert_true(retired.inbox.take() is Some(Nak))
      let (link, _, restart) = lease_transition(
        settings,
        settings.initial_uplink(),
        successor.inbox.take(),
        12UL,
        None,
      )
      assert_true(link.state == Bound && !restart)
      assert_eq(link.expires_at, Some(70UL))
    })
  })
}

///|
test "one ACK replaces both DNS choices even with identical public link and deadline" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let env = wan_environment()
  let radio : @model.IPv4Interface = { address: "10.43.0.1", prefix: 24, }
  fn apply(
    current : @model.Uplink,
    previous : String?,
  ) -> (@model.Uplink, String?, Bool) {
    let event = lease_event("renew", key => env.get(key), 10UL)
    lease_transition(settings, current, event, 12UL, Some(radio), previous~)
  }
  let (first, old, restart) = apply(settings.initial_uplink(), None)
  assert_false(restart)
  assert_eq(old, Some("203.0.113.54"))
  env["dns"] = " 203.0.113.53  203.0.113.55 203.0.113.56 "
  let replacement = Some("203.0.113.55")
  assert_eq(apply(first, old), (first, replacement, false))
  for option in ["combined", "split", "dhcp", "dns", "native"] {
    let lan = Listeners::new(Lan, option=Some(option))
    let before = lan.upstreams(first, old)
    let after = lan.upstreams(first, replacement)
    assert_eq(before != after, option is ("dns" | "native"))
    let radio_listener = Listeners::new(Radio, option=Some(option))
    assert_eq(radio_listener.upstreams(first, old), (None, None))
    let renewed = { ..first, expires_at: Some(120UL), }
    assert_eq(lan.upstreams(renewed, old), before)
    assert_eq(lan.upstreams(first.lost(), old), (None, None))
    let fixed = @model.Settings::initial().initial_uplink()
    assert_eq(lan.upstreams(fixed, old), (fixed.resolver, None))
  }
  for
    bad in [
      "", "203.0.113.53", "10.43.0.7", "10.42.0.1", "192.0.2.40", "192.0.2.255",
      "127.0.0.1", "224.0.0.1", "not-an-address",
    ] {
    env["dns"] = "203.0.113.53 " + bad
    assert_eq(apply(first, old), (first, None, false))
  }
  env["dns"] = "10.42.0.1 203.0.113.54"
  assert_eq(apply(first, old), (first.lost(), None, true))
  env["dns"] = "203.0.113.53 203.0.113.54"
  assert_eq(apply(first.lost(), None), (first, old, false))
}
