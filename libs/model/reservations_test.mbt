///|
test "reservations are optional only on a complete wired plan" {
  let base = @model.Settings::initial()
  let original = base.encode()
  assert_false(original.contains("reservations"))
  assert_eq(@model.Settings::decode(original).reservations, [])
  let entry : @model.AddressReservation = {
    mac: "02:00:00:00:00:ab",
    address: base.last,
  }
  let plan = { ..base, reservations: [entry], }
  assert_eq(plan.problem(), None)
  assert_eq(@model.Settings::decode(plan.encode()), plan)
  assert_true(plan.retains_reservations(plan))
  assert_true(base.retains_reservations(plan))
  assert_false(plan.retains_reservations(base))
  assert_false(
    { ..plan, reservations: [{ ..entry, address: base.first, }], }.retains_reservations(
      plan,
    ),
  )
  let upper = plan.encode().replace(old=entry.mac, new="02:00:00:00:00:AB")
  assert_eq(@model.Settings::decode(upper), plan)
  for
    malformed in [
      original.replace(old="}", new=",\"unknown\":1}"),
      original.replace(old="}", new=",\"reservations\":null}"),
      original.replace(old="}", new=",\"reservations\":[{}]}"),
      plan.encode().replace(old="\"mac\"", new="\"name\":\"client\",\"mac\""),
      plan
      .encode()
      .replace(old="\"mac\"", new="\"address\":\"10.42.0.1\",\"mac\""),
      plan.encode().replace(old="\"wan_mode\"", new="\"mode\""),
    ] {
    try @model.Settings::decode(malformed) catch {
      _ => ()
    } noraise {
      _ => fail("accepted incomplete reservation")
    }
  }
}

///|
test "each reservation has a distinct unicast MAC and address in the active range" {
  let base = @model.Settings::initial()
  let entry : @model.AddressReservation = {
    mac: "02:00:00:00:00:ab",
    address: base.first,
  }
  for
    mac in [
      "", "00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff", "01:00:5e:10:01:02", "02:00:00:00:00:zz",
      "02:00:00:00:00:00\n", "2:0:0:0:0:1",
    ] {
    assert_eq(
      { ..base, reservations: [{ ..entry, mac, }], }.problem(),
      Some(ReservationInvalid),
    )
  }
  for
    address in [
      base.lan,
      "10.42.0.99",
      "10.42.0.151",
      "10.42.1.100",
      "10.42.0.0100",
    ] {
    assert_eq(
      { ..base, reservations: [{ ..entry, address, }], }.problem(),
      Some(ReservationInvalid),
    )
  }
  for
    duplicate in [
      { ..entry, mac: "02:00:00:00:00:ac", },
      { mac: "02:00:00:00:00:AB", address: base.last, },
    ] {
    assert_eq(
      { ..base, reservations: [entry, duplicate], }.problem(),
      Some(ReservationDuplicate),
    )
  }
  let rows : Array[@model.AddressReservation] = Array::makei(
    @model.MAX_RESERVATIONS,
    i => { mac: "aE:00:00:00:00:\{i + 10}", address: "10.42.0.\{100 + i}", },
  )
  let full = { ..base, reservations: rows, }
  assert_eq(full.problem(), None)
  assert_true(full.encode().length() < 4096)
  assert_eq(@model.Settings::decode(full.encode()).problem(), None)
  assert_eq(
    { ..base, reservations: [entry, ..rows], }.problem(),
    Some(ReservationLimit),
  )
}

///|
test "a reservation can pin the current owner but cannot displace another lease" {
  let base = @model.Settings::initial()
  let entry : @model.AddressReservation = {
    mac: "aE:00:00:00:00:ab",
    address: base.first,
  }
  let plan = { ..base, reservations: [entry], }
  let lease : @model.Lease = {
    name: "",
    address: base.first,
    expires: "30",
    mac: "ae:00:00:00:00:AB",
  }
  let other = { ..lease, mac: "02:00:00:00:00:01", }
  assert_false(plan.lease_conflict([lease], None))
  assert_true(plan.lease_conflict([other], None))
  assert_false(plan.lease_conflict([other], None, existing=plan.reservations))
  assert_true(
    plan.lease_conflict(
      [{ ..other, address: base.lan, }],
      None,
      existing=plan.reservations,
    ),
  )
  assert_true(plan.lease_conflict([other], Some(29UL)))
  assert_false(plan.lease_conflict([other], Some(30UL)))
  assert_true(plan.protects(base.first, None))
  assert_false(plan.protects(base.last, None))
}
