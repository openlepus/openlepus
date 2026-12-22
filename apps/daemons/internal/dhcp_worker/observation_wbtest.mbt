///|
test "idle reports distinguish no input, receive error, storage and delivery" {
  let trace = observation()
  assert_eq(
    trace.sample(),
    Some(
      "dhcp counts received=0 recv_error=0 unavailable=0 suppressed=0 send_failed=0 sent=0\n",
    ),
  )
  assert_eq(trace.sample(), None)
  trace.received = 3
  for result in [Sent, Suppressed, SendFailed] {
    trace.record(result)
  }
  assert_eq(
    trace.sample(),
    Some(
      "dhcp counts received=3 recv_error=0 unavailable=0 suppressed=1 send_failed=1 sent=1\n",
    ),
  )
  for i in 4..<10 {
    trace.received = i
    assert_true(trace.sample() is Some(_))
  }
  trace.received = 10
  assert_eq(trace.sample(), None)
  assert_true(
    trace.sample(recv_error=1).unwrap().contains("recv_error=1 unavailable=0"),
  )
  assert_true(
    observation()
    .sample(unavailable=1)
    .unwrap()
    .contains("recv_error=0 unavailable=1"),
  )
}
