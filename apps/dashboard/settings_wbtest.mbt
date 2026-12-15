///|
test "prefix drafts cannot silently change notation or round to an integer" {
  for text in ["", " 24", "24 ", "01", "+9", "/9", "2_4", "23.9", "300", "0"] {
    assert_eq(prefix_length(text), 0)
  }
  for n in 1..<=30 {
    assert_eq(prefix_length(n.to_string()), n)
  }
}

///|
test "a draft uses the latest lease and wireless constraints from the shared feed" {
  let sample = network_fixture()
  let draft = { ..sample.settings, lan: "10.42.0.75", }
  let lease : @model.Lease = {
    name: "client",
    mac: "02:00:00:00:00:02",
    address: draft.lan,
    expires: "0",
  }
  assert_eq(wired_problem(draft, sample), None)
  assert_eq(
    wired_problem(draft, { ..sample, leases: [lease], }),
    Some(LeaseConflict),
  )
  let reserved = Some(draft.port(Lan))
  assert_eq(
    wired_problem(draft, { ..sample, wireless_subnet: reserved, }),
    Some(Problem(NetworkOverlap)),
  )
}
