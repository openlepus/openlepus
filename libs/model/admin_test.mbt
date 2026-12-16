///|
test "confirmation binds one activation and deadline without private input" {
  let ack : @model.Confirmation = { trial_id: "active", deadline: 123, }
  assert_eq(@model.Confirmation::decode(ack.encode()), ack)
  assert_true(ack.matches(Some("active"), 123))
  assert_false(ack.matches(Some("earlier"), 123))
  assert_false(ack.matches(Some("active"), 124))
  assert_false(ack.matches(None, 123))
  let missing = { ..ack, trial_id: "", }
  assert_false(missing.matches(Some(""), 123))
  for
    data in [
      "123", "{\"deadline\":123}", "{\"deadline\":123,\"trial_id\":\"a\",\"trial_id\":\"b\"}",
      "{\"deadline\":123,\"trial_id\":\"a\",\"extra\":0}",
    ] {
    try @model.Confirmation::decode(data) catch {
      _ => ()
    } noraise {
      _ => fail("invalid confirmation accepted")
    }
  }
}

///|
test "management links contain only an unambiguous IPv4 host" {
  assert_eq(@model.management_url("172.22.9.1"), Some("https://172.22.9.1/"))
  for
    address in [
      "", "10.42.0.1:8080", "10.42.0.1/24", "10.042.0.1", "10.42.0.1@example.test",
    ] {
    assert_eq(@model.management_url(address), None)
  }
}

///|
test "admin routes round-trip without changing existing clients' paths" {
  let routes : Array[(@model.AdminAction, String)] = [
    (Configure(Wired, Apply), "/api/v1/config"),
    (Configure(Wired, Confirm), "/api/v1/confirm"),
    (Configure(Wireless, Apply), "/api/v1/wireless"),
    (Configure(Wireless, Confirm), "/api/v1/wireless/confirm"),
    (System(Install), "/api/v1/update"),
    (System(Confirm), "/api/v1/update/confirm"),
    (System(Reset), "/api/v1/reset"),
  ]
  for (action, path) in routes {
    assert_eq(action.path(), path)
    assert_eq(@model.AdminAction::parse(path), Some(action))
  }
  assert_eq(@model.AdminAction::parse("/api/v1/config/confirm"), None)
}
