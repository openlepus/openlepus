///|
test "only unambiguous lab addresses and disjoint pools are accepted" {
  let s = @model.Settings::initial()
  assert_eq(@model.Settings::decode(s.encode()), s)
  assert_eq(s.problem(), None)
  for
    bad in [
      { ..s, wan: s.gateway, },
      { ..s, wan: "10.42.0.3", },
      { ..s, lan: s.first, },
      { ..s, lan: "10.42.0.01", },
      { ..s, first: "10.42.0.151", },
      { ..s, last: "10.42.1.200", },
      { ..s, last: "10.42.0.255", },
      { ..s, gateway: "192.0.2.1\n", },
    ] {
    assert_true(bad.problem() is Some(_))
  }
}
