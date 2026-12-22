///|
test "confirmation binds one activation and deadline without private input" {
  let ack : @model.Confirmation = { trial_id: "active", deadline: 123, }
  assert_eq(@model.Confirmation::decode(ack.encode()), ack)
  assert_eq(@model.Confirmation::from_trial(Some("active"), 123), Some(ack))
  for
    (id, end) in [
      (None, 123),
      (Some(""), 123),
      (Some("active"), 0),
      (Some("active"), -1),
    ] {
    assert_eq(@model.Confirmation::from_trial(id, end), None)
    assert_false({ ..ack, deadline: end, }.matches(id, end))
  }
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
    (System(Restart), "/api/v1/restart"),
    (System(Reset), "/api/v1/reset"),
    (ManagerRestart, "/api/v1/service/manager"),
    (NetworkRestart, "/api/v1/service/network"),
    (ManagerResult, "/api/v1/service/manager/result"),
    (NetworkResult, "/api/v1/service/network/result"),
    (ServiceResult, "/api/v1/service/restart/result"),
    (ServiceRestart, "/api/v1/service/restart"),
  ]
  for (action, path) in routes {
    assert_eq(action.path(), path)
    assert_eq(@model.AdminAction::parse(path), Some(action))
  }
  assert_eq(@model.AdminAction::parse("/api/v1/config/confirm"), None)
}

///|
test "restart requires a single explicit boot session" {
  let id = "12345678-1234-1234-1234-123456789abc"
  let request : @model.RestartRequest = { restart: id, }
  let data = request.encode()
  assert_eq(@model.RestartRequest::decode(data), request)
  for
    invalid in [
      "{}",
      @model.reset_body(),
      "{\"restart\":\"\"}",
      "{\"restart\":\"\{id}\",\"reset\":true}",
      "{\"restart\":\"\{id}\",\"restart\":\"\{id}\"}",
    ] {
    assert_true(
      (Some(@model.RestartRequest::decode(invalid)) catch { _ => None }) is None,
    )
  }
}

///|
test "TF reset needs a distinct confirmation and boot review" {
  let session = "36d86158-a9a1-427a-b8b5-165c44722200"
  let body = @model.tf_reset_body(session)
  assert_eq(@model.decode_tf_reset(body).restart, session)
  for
    text in [
      @model.reset_body(),
      @model.tf_reset_body(""),
      body.replace(old="RESET", new="reset"),
      body.replace(old="{", new="{\"reset\":\"RESET\","),
    ] {
    assert_true(
      (Some(@model.decode_tf_reset(text)) catch { _ => None }) is None,
    )
  }
}
