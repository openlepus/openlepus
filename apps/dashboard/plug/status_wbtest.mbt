///|
test "a relay update cannot revive a frozen or failed hardware feed" {
  let start : Samples = Starting
  assert_eq(start.status(true), "loading")
  assert_eq(start.observe(None).status(true), "stale")
  let live = start.observe(Some(1500.0))
  assert_eq(live.status(true), "fresh")
  assert_eq(live.status(false), "partial")
  let frozen = live.observe(Some(1500.0))
  assert_eq(frozen.status(true), "stale")
  let retry = frozen.observe(None).observe(Some(1500.0))
  assert_eq(retry.status(true), "stale")
  assert_eq(retry.observe(Some(2000.0)).status(true), "fresh")
  assert_eq(retry.observe(Some(0.0)).status(true), "fresh")
}

///|
test "relay commands wait for an observation and cannot replay while pending" {
  let initial = (0, 0, 0)
  assert_eq(relay_request(initial, false), None)
  let ready = next_relay(initial, 0, false)
  assert_eq(relay_request(ready, false), Some(1))
  let lost = next_relay((0, 1, 1), -1, false)
  let recovered = next_relay(lost, 1, false)
  assert_eq(relay_request(recovered, true), None)
  let ack = next_relay(recovered, 1, true)
  assert_eq(relay_request(ack, false), Some(0))
  assert_eq(relay_request(ack, true), Some(2))
  assert_eq(relay_request(next_relay(recovered, -1, true), false), None)
}

///|
test "relay observations accept binary output and fail closed on invalid data" {
  assert_eq(relay_state(decode_response("{\"on\":1}")), 1)
  assert_eq(relay_state(decode_response("{\"on\":0}")), 0)
  for body in ["{", "{}", "{\"on\":2}", "{\"on\":true}"] {
    assert_eq(relay_state(decode_response(body)), -1)
  }
}
