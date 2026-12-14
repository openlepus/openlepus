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
