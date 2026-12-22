///|
test "restart gate binds requests to owner, epoch and availability" {
  let gate = @service.RestartGate::new("owner-1").unwrap()
  let request : @service.RestartRequest = {
    owner: "owner-1",
    operation: "operation-1",
    target: LanDhcp,
    epoch: 3UL,
  }
  assert_true(@service.RestartGate::new("") is None)
  assert_true(@service.RestartGate::new("invalid/path") is None)
  assert_true(
    @service.RestartGate::new(
      "01234567890123456789012345678901234567890123456789012345678901234",
    )
    is None,
  )
  assert_eq(
    gate.admit({ ..request, operation: "", }, epoch=3UL, available=true),
    Invalid,
  )
  assert_eq(
    gate.admit({ ..request, epoch: 0UL, }, epoch=0UL, available=true),
    Invalid,
  )
  assert_eq(
    gate.admit({ ..request, owner: "old-owner", }, epoch=3UL, available=true),
    Stale,
  )
  assert_eq(gate.admit(request, epoch=4UL, available=true), Stale)
  assert_eq(gate.admit(request, epoch=3UL, available=false), Unavailable)
  assert_eq(gate.admit(request, epoch=3UL, available=true), Accepted)
  assert_eq(gate.admit(request, epoch=4UL, available=false), Pending)
  for other in [{ ..request, target: LanDns, }, { ..request, epoch: 2UL, }] {
    assert_eq(gate.admit(other, epoch=3UL, available=true), Conflict)
    assert_false(gate.finish(other, RestartSucceeded))
    assert_eq(gate.admit(request, epoch=3UL, available=true), Pending)
  }
  assert_false(
    gate.finish({ ..request, operation: "operation-2", }, RestartSucceeded),
  )
  let next = { ..request, operation: "operation-2", epoch: 4UL, }
  assert_eq(gate.admit(next, epoch=4UL, available=true), Busy)
  assert_false(gate.finish(next, RestartSucceeded))
  assert_true(gate.finish(request, RestartFailed))
  assert_false(gate.finish(request, RestartSucceeded))
  assert_eq(
    gate.admit(request, epoch=4UL, available=true),
    Finished(RestartFailed),
  )
  assert_eq(
    gate.admit({ ..request, target: LanDns, }, epoch=4UL, available=true),
    Conflict,
  )
  assert_eq(gate.admit(next, epoch=4UL, available=true), Accepted)
  assert_false(gate.finish(request, RestartSucceeded))
  assert_true(gate.finish(next, RestartSucceeded))
  assert_eq(
    gate.admit(next, epoch=5UL, available=false),
    Finished(RestartSucceeded),
  )
}

///|
test "restart request codec is bounded and rejects malformed fields" {
  let request : @service.RestartRequest = {
    owner: "owner-1",
    operation: "operation-1",
    target: LanDhcp,
    epoch: 17UL,
  }
  for
    target in [
      @service.RestartTarget::Manager,
      Network,
      Https,
      Ntp,
      LanDhcp,
      LanDns,
      RadioDhcp,
      RadioDns,
    ] {
    let value = { ..request, target, }
    assert_eq(@service.RestartRequest::decode(value.encode()), value)
  }
  for
    invalid in [
      "{}", "{\"owner\":\"o\",\"operation\":\"x\",\"target\":\"lan-dhcpd\",\"epoch\":\"0\"}",
      "{\"owner\":\"o\",\"operation\":\"x\",\"target\":\"lan-dhcpd\",\"epoch\":\"01\"}",
      "{\"owner\":\"o\",\"operation\":\"x\",\"target\":\"lan-dhcpd\",\"epoch\":\"18446744073709551616\"}",
      "{\"owner\":\"o\",\"operation\":\"x\",\"target\":\"unknown\",\"epoch\":\"1\"}",
      "{\"owner\":\"o\",\"operation\":\"x\",\"target\":\"lan-dhcpd\",\"epoch\":\"1\",\"extra\":true}",
      "{\"owner\":\"o\",\"owner\":\"p\",\"operation\":\"x\",\"target\":\"lan-dhcpd\",\"epoch\":\"1\"}",
    ] {
    let rejected = try {
      ignore(@service.RestartRequest::decode(invalid))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "restart snapshots and outcomes preserve scope and reject invalid input" {
  let snapshot : @service.RestartSnapshot = {
    owner: "owner-1",
    lan_dhcp: Some(7UL),
    lan_dns: None,
    https: Some(2UL),
    ntp: None,
  }
  assert_eq(@service.RestartSnapshot::decode(snapshot.encode()), snapshot)
  let outcome : @service.RestartAdmission = Finished(RestartFailed)
  assert_eq(@service.RestartAdmission::from_wire(outcome.wire()), Some(outcome))
  assert_true(@service.RestartAdmission::from_wire("restarted") is None)
  for
    text in [
      "{\"owner\":\"a\",\"lan-dhcpd\":\"0\",\"lan-dnsd\":null,\"httpd\":null,\"ntpd\":null}",
      "{\"owner\":\"a\",\"lan-dhcpd\":\"01\",\"lan-dnsd\":null,\"httpd\":null,\"ntpd\":null}",
      "{\"owner\":\"a\",\"lan-dhcpd\":null,\"lan-dnsd\":null,\"httpd\":null,\"ntpd\":null,\"extra\":true}",
      "{\"owner\":\"a\",\"owner\":\"b\",\"lan-dhcpd\":null,\"lan-dnsd\":null,\"httpd\":null,\"ntpd\":null}",
    ] {
    let rejected = try {
      ignore(@service.RestartSnapshot::decode(text))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "reviewed restart intent binds exactly one supported role and epoch" {
  let intent : @service.RestartIntent = {
    operation: None,
    owner: "owner-1",
    target: LanDns,
    epoch: 7UL,
  }
  assert_eq(@service.RestartIntent::decode(intent.encode()), intent)
  let https = { ..intent, target: Https, operation: Some("op-7"), }
  let ntp = { ..intent, target: Ntp, }
  assert_eq(@service.RestartIntent::decode(https.encode()), https)
  assert_eq(@service.RestartIntent::decode(ntp.encode()), ntp)
  for
    text in [
      "{\"owner\":\"owner-1\",\"target\":\"httpd\",\"epoch\":\"7\"}", "{\"owner\":\"owner-1\",\"target\":\"ntpd\",\"epoch\":\"7\",\"operation\":\"op-7\"}",
      "{}", "{\"owner\":\"owner-1\",\"target\":\"manager\",\"epoch\":\"7\"}", "{\"owner\":\"owner-1\",\"target\":\"lan-dnsd\",\"epoch\":\"0\"}",
      "{\"owner\":\"owner-1\",\"target\":\"lan-dnsd\",\"epoch\":\"7\",\"pid\":1}",
      "{\"owner\":\"owner-1\",\"target\":\"lan-dnsd\",\"target\":\"lan-dhcpd\",\"epoch\":\"7\"}",
    ] {
    let rejected = try {
      ignore(@service.RestartIntent::decode(text))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "supervisor snapshot identifies roles without exposing process identifiers" {
  let snapshot : @service.SupervisorRestartSnapshot = {
    owner: "boot-1",
    manager: Some(1UL),
    network: None,
  }
  let encoded = snapshot.encode()
  assert_eq(@service.SupervisorRestartSnapshot::decode(encoded), snapshot)
  for
    text in [
      "{}", "{\"owner\":\"boot\",\"manager\":\"0\",\"network\":null}", "{\"owner\":\"boot\",\"manager\":\"01\",\"network\":null}",
      "{\"owner\":\"boot\",\"manager\":\"18446744073709551616\",\"network\":null}",
      "{\"owner\":\"boot\",\"manager\":null,\"network\":null,\"pid\":5}", "{\"owner\":\"boot\",\"manager\":null,\"manager\":\"1\",\"network\":null}",
      "{\"owner\":\"bad/path\",\"manager\":null,\"network\":null}",
    ] {
    let rejected = try {
      ignore(@service.SupervisorRestartSnapshot::decode(text))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "supervisor intent accepts only its own named roles and canonical epochs" {
  let intent : @service.SupervisorRestartIntent = {
    owner: "boot-1",
    operation: "restart-1",
    target: Manager,
    epoch: 5UL,
  }
  for target in [@service.RestartTarget::Manager, Network] {
    let value = { ..intent, target, }
    assert_eq(@service.SupervisorRestartIntent::decode(value.encode()), value)
    assert_eq(@service.RestartRequest::decode(value.encode()), value.request())
  }
  for
    text in [
      "{}", "{\"owner\":\"boot-1\",\"operation\":\"x\",\"target\":\"lan-dnsd\",\"epoch\":\"1\"}",
      "{\"owner\":\"boot-1\",\"operation\":\"x\",\"target\":\"httpd\",\"epoch\":\"1\"}",
      "{\"owner\":\"boot-1\",\"operation\":\"x\",\"target\":\"manager\",\"epoch\":\"0\"}",
      "{\"owner\":\"boot-1\",\"operation\":\"x\",\"target\":\"network\",\"epoch\":\"01\"}",
      "{\"owner\":\"boot-1\",\"operation\":\"x\",\"target\":\"manager\",\"epoch\":\"1\",\"pid\":5}",
      "{\"owner\":\"boot-1\",\"operation\":\"x\",\"target\":\"manager\",\"target\":\"network\",\"epoch\":\"1\"}",
      "{\"owner\":\"boot-1\",\"operation\":\"\",\"target\":\"manager\",\"epoch\":\"1\"}",
    ] {
    let rejected = try {
      ignore(@service.SupervisorRestartIntent::decode(text))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
  let rejected = try {
    ignore(@service.RestartIntent::decode(intent.encode()))
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}

///|
test "owner replacement isolates cancellation and late completion" {
  let old = @service.RestartGate::new("first").unwrap()
  let fresh = @service.RestartGate::new("replacement").unwrap()
  let request : @service.RestartRequest = {
    owner: "first",
    operation: "same",
    target: Manager,
    epoch: 7UL,
  }
  let next = { ..request, owner: "replacement", }
  assert_eq(old.admit(request, epoch=7UL, available=true), Accepted)
  assert_eq(fresh.admit(request, epoch=7UL, available=true), Stale)
  assert_eq(fresh.admit(next, epoch=7UL, available=true), Accepted)
  assert_false(fresh.finish(request, RestartSucceeded))
  assert_true(old.finish(request, RestartFailed))
  assert_false(old.finish(request, RestartSucceeded))
  assert_eq(
    old.admit(request, epoch=8UL, available=false),
    Finished(RestartFailed),
  )
  assert_eq(fresh.admit(next, epoch=8UL, available=false), Pending)
  assert_true(fresh.finish(next, RestartSucceeded))
  assert_eq(
    fresh.admit(next, epoch=8UL, available=false),
    Finished(RestartSucceeded),
  )
}
