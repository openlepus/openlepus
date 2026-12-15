///|
test "a missing gateway reply requires an actual transmission" {
  assert_eq(
    ping_result(0, "1 packets transmitted, 1 packets received, 0% packet loss"),
    Reply,
  )
  assert_eq(
    ping_result(
      1, "1 packets transmitted, 0 packets received, 100% packet loss",
    ),
    NoReply,
  )
  assert_eq(
    ping_result(1, "0 packets transmitted, 0 packets received"),
    Unverified,
  )
  assert_eq(ping_result(1, "network unreachable"), Unverified)
  assert_eq(ping_result(2, ""), Unverified)
}

///|
test "only an explicit AP state can establish readiness" {
  assert_eq(ap_readiness("state=ENABLED\nssid=example\n"), Ready)
  assert_eq(ap_readiness("state=DISABLED"), Unready)
  for
    text in [
      "", "FAIL", "state=ENABLED?", "other_state=ENABLED", "state=DISABLED\nstate=ENABLED",
    ] {
    assert_eq(ap_readiness(text), Unknown)
  }
}

///|
test "a departed, unauthorized or repeated station cannot add a client" {
  let records =
    #|02:00:00:00:01:00
    #|flags=[AUTH][ASSOC]
    #|02:00:00:00:02:AB
    #|flags=[AUTH][ASSOC][AUTHORIZED]
    #|inactive_msec=4
    #|02:00:00:00:02:ab
    #|flags=[AUTH][ASSOC][AUTHORIZED]
    #|02:00:00:00:03:00
    #|flags=[AUTH][AUTHORIZED]
  assert_eq(associated(records), Some(["02:00:00:00:02:ab"]))
  assert_eq(associated("02:00:00:00:02:ab\nflags=[AUTH]"), Some([]))
  assert_eq(associated(""), Some([]))
  for
    invalid in [
      "FAIL", "FAIL=1", "not a station", "flags=[ASSOC][AUTHORIZED]", "02:00:00:00:02:ab",
      "02:00:00:00:02:ab\n02:00:00:00:02:cd\nflags=[ASSOC][AUTHORIZED]",
    ] {
    assert_eq(associated(invalid), None)
  }
}
