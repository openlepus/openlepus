///|
fn routed_plan() -> @model.Settings {
  {
    wan_mode: Static,
    wan: "198.51.100.130",
    wan_prefix: 26,
    gateway: "198.51.100.129",
    resolver: "203.0.113.53",
    lan: "172.22.9.254",
    lan_prefix: 23,
    first: "172.22.8.255",
    last: "172.22.9.0",
    reservations: [],
    allow_http: false,
  }
}

///|
test "platform addresses retain host bytes and reject invalid settings" {
  let port : @model.IPv4Interface = { address: "198.51.100.130", prefix: 26, }
  assert_eq(port.bytes(), b"\xc6\x33\x64\x82")
  assert_eq(@model.ipv4_bytes("198.51.100.130"), Some(b"\xc6\x33\x64\x82"))
  assert_eq(@model.ipv4_bytes("198.051.100.130"), None)
  for address in ["198.051.100.130", "127.0.0.1", "198.51.100.128"] {
    let invalid : @model.IPv4Interface = { address, prefix: 26, }
    assert_true(
      try {
        invalid.bytes() |> ignore
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
test "each port has its own host address, network and mask" {
  let s = routed_plan()
  for plan in [@model.Settings::initial(), s] {
    assert_eq(@model.Settings::decode(plan.encode()), plan)
    assert_eq(plan.problem(), None)
  }
  assert_eq(s.port(Wan).cidr(), "198.51.100.130/26")
  assert_eq(s.port(Wan).network(), "198.51.100.128/26")
  assert_eq(s.port(Wan).netmask(), "255.255.255.192")
  assert_eq(s.port(Lan).cidr(), "172.22.9.254/23")
  assert_eq(s.port(Lan).network(), "172.22.8.0/23")
  assert_eq(s.port(Lan).netmask(), "255.255.254.0")
  let tiny = {
    ..s,
    wan_prefix: 30,
    lan_prefix: 30,
    first: "172.22.9.253",
    last: "172.22.9.253",
  }
  assert_eq(tiny.problem(), None)
  assert_eq(tiny.port(Lan).network(), "172.22.9.252/30")
  assert_eq(tiny.port(Lan).netmask(), "255.255.255.252")
}

///|
test "only canonical unicast hosts reach a kernel or daemon argument" {
  let s = routed_plan()
  for
    bad in [
      "", "198.51.100", "198.51..1", "1.2.3.4.5", "01.2.3.4", "198.51.100.256", "198.51.100.130\n",
      "198.51.100.+1", "198.51.100.1_3", "198.51.100.130/26", "0.0.0.0", "0.1.2.3",
      "127.0.0.1", "224.0.0.1", "240.0.0.1", "255.255.255.255",
    ] {
    assert_eq({ ..s, wan: bad, }.problem(), Some(WanRange))
    assert_eq({ ..s, lan: bad, }.problem(), Some(LanRange))
    assert_eq({ ..s, resolver: bad, }.problem(), Some(ResolverInvalid))
  }
  for prefix in [-1, 0, 31, 32, 33, 256] {
    assert_eq({ ..s, wan_prefix: prefix, }.problem(), Some(WanPrefix))
    assert_eq({ ..s, lan_prefix: prefix, }.problem(), Some(LanPrefix))
  }
  for bad in ["198.51.100.128", "198.51.100.191"] {
    assert_eq({ ..s, wan: bad, }.problem(), Some(WanRange))
  }
  for bad in [s.wan, "198.51.100.128", "198.51.100.191", "198.51.100.193"] {
    assert_eq({ ..s, gateway: bad, }.problem(), Some(WanGateway))
  }
  assert_eq({ ..s, gateway: "198.51.100.190", }.problem(), None)
  for bad in [s.wan, s.lan, s.first, "198.51.100.128", "198.51.100.191"] {
    assert_eq({ ..s, resolver: bad, }.problem(), Some(ResolverInvalid))
  }
  assert_eq({ ..s, resolver: s.gateway, }.problem(), None)
}

///|
test "pool bounds and conflicts follow the full prefix across octets" {
  let s = routed_plan()
  for bad in ["172.22.8.0", "172.22.9.255"] {
    assert_eq({ ..s, lan: bad, }.problem(), Some(LanRange))
  }
  for bad in ["172.22.7.254", "172.22.8.0", "172.22.9.255", "172.22.10.1"] {
    assert_eq({ ..s, first: bad, }.problem(), Some(PoolSubnet))
    assert_eq({ ..s, last: bad, }.problem(), Some(PoolSubnet))
  }
  assert_eq({ ..s, first: s.last, last: s.first, }.problem(), Some(PoolOrder))
  for bad in [s.first, s.last] {
    assert_eq({ ..s, lan: bad, }.problem(), Some(PoolConflict))
  }
  let wider = { ..s, first: "172.22.8.1", last: "172.22.9.200", }
  assert_eq({ ..wider, lan: "172.22.9.1", }.problem(), Some(PoolConflict))
}

///|
test "a trial cannot lease the management address needed for rollback" {
  let initial = @model.Settings::initial()
  let candidate = {
    ..initial,
    lan: "10.42.0.254",
    first: initial.lan,
    last: initial.lan,
  }
  assert_eq(candidate.problem(), None)
  assert_eq(
    candidate.problem(rollback_lan=Some(initial.lan)),
    Some(PoolConflict),
  )
  assert_eq(candidate.problem(rollback_lan=Some(candidate.lan)), None)
}

///|
test "nested or identical networks conflict and adjacent networks remain usable" {
  let s = routed_plan()
  for prefix in [24, 26, 30] {
    assert_eq(
      { ..s, lan: "198.51.100.129", lan_prefix: prefix, }.problem(),
      Some(NetworkOverlap),
    )
  }
  let adjacent = {
    ..s,
    lan: "198.51.100.193",
    lan_prefix: 26,
    first: "198.51.100.194",
    last: "198.51.100.254",
  }
  assert_eq(adjacent.problem(), None)
  for role in [@model.InterfaceRole::Wan, Lan] {
    assert_eq(s.problem(wireless=Some(s.port(role))), Some(NetworkOverlap))
  }
  let radio : @model.IPv4Interface = { address: "10.43.0.1", prefix: 24, }
  assert_eq(s.problem(wireless=Some(radio)), None)
  let local_dns = { ..s, resolver: radio.address, }
  assert_eq(local_dns.problem(), None)
  assert_eq(local_dns.problem(wireless=Some(radio)), Some(ResolverInvalid))
}

///|
test "moving the pool cannot free a management address held by a client" {
  let s = routed_plan()
  let lease : @model.Lease = {
    address: s.lan,
    mac: "02:00:00:00:00:01",
    expires: "51",
    name: "client",
  }
  assert_true(s.lease_conflict([lease], Some(50UL)))
  assert_true(s.lease_conflict([lease], None))
  assert_false(s.lease_conflict([lease], Some(51UL)))
  assert_false(s.lease_conflict([{ ..lease, address: s.first, }], Some(50UL)))
  for expires in ["0", "bad"] {
    assert_true(s.lease_conflict([{ ..lease, expires, }], Some(51UL)))
  }
}

///|
test "a wired plan requires every field except reservations" {
  fn reject(text : String) -> Unit raise {
    try @model.Settings::decode(text) catch {
      _ => ()
    } noraise {
      _ => fail("invalid IPv4 plan accepted")
    }
  }
  let plan = routed_plan().encode()
  guard @json.parse(plan) is Object(fields) else { fail("expected a plan") }
  for key in fields.keys() {
    let incomplete = fields.copy()
    incomplete.remove(key)
    reject(Json::object(incomplete).stringify())
  }
  reject(plan.replace(old="}", new=",\"wan_prefix\":25}"))
  for prefix in [Json::number(24.5), Json::string("24")] {
    fields["wan_prefix"] = prefix
    reject(Json::object(fields).stringify())
  }
  for key in ["wan_mode", "wan_prefix", "lan_prefix", "resolver"] {
    fields.remove(key)
  }
  reject(Json::object(fields).stringify())
}
