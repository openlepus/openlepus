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

///|
test "an unverified observation cannot bridge two wired activations" {
  let saved = @model.Settings::initial()
  fn observe(review : WiredReview, id : String?) -> WiredReview {
    review.pending(
      @model.Confirmation::from_trial(id, 30),
      controlled=true,
      setup=None,
    )
  }
  let first = observe(Confirmed(saved), Some("a"))
  assert_true(
    first.pending(
      @model.Confirmation::from_trial(Some("a"), 30),
      controlled=false,
      setup=None,
    )
    is Pending(Some(_), Some(before), ..) &&
    before == saved,
  )
  assert_true(observe(first, Some("b")) is Pending(Some(_), None, ..))
  assert_true(
    first.pending(
      @model.Confirmation::from_trial(Some("a"), 31),
      controlled=true,
      setup=None,
    )
    is Pending(Some(_), None, ..),
  )
  for id in [None, Some("")] {
    let gap = observe(first, id)
    assert_true(gap is Pending(None, None, ..))
    assert_true(observe(gap, id) is Pending(None, None, ..))
    assert_true(observe(gap, Some("a")) is Pending(Some(_), None, ..))
    assert_true(observe(gap, Some("b")) is Pending(Some(_), None, ..))
    assert_true(observe(Confirmed(saved), id) is Pending(None, None, ..))
  }
  let setup = Some((saved.lan, saved))
  assert_true(
    first.pending(None, controlled=false, setup~)
    is Pending(None, None, setup=Some(_)),
  )
}
