///|
test "only the exact BPI-R3 device-tree identity selects the watchdog" {
  assert_true(r3_compatible("bananapi,bpi-r3\u0000mediatek,mt7986a\u0000"))
  for
    model in [
      "", "linux,dummy-virt\u0000", "bananapi,bpi-r3", "bananapi,bpi-r3-mini\u0000",
      "other\u0000bananapi,bpi-r3\u0000",
    ] {
    assert_false(r3_compatible(model))
  }
}

///|
fn test_timer(feed : () -> Int32) -> Watchdog {
  { feed, interval: FEED_MS, due: 5000L, state: Feeding, }
}

///|
test "idle waits are bounded without delaying child reaping or restart" {
  let mut feeds = 0
  let timer = test_timer(() => {
    feeds += 1
    0
  })
  assert_eq(timer.wait(-1, 0L, 0L), 5000)
  assert_eq(timer.wait(0, 10L, 10L), 0)
  assert_eq(timer.wait(2000, 100L, 100L), 2000)
  assert_eq(timer.wait(8000, 4100L, 4100L), 900)
  assert_eq(timer.wait(-1, 4999L, 4999L), 1)
  assert_eq(feeds, 0)
  assert_eq(timer.wait(-1, 5000L, 5000L), 5000)
  assert_eq(timer.wait(2000, 5000L, 5000L), 2000)
  assert_eq(feeds, 1)
  // A delayed pass sends one keepalive and schedules from its completion.
  assert_eq(timer.wait(-1, 16500L, 16400L), 5000)
  assert_eq(feeds, 2)
  assert_eq(timer.due, 21500L)
}

///|
test "repeated stale checkpoints with a live PID 1 cannot feed the timer" {
  let mut feeds = 0
  let timer = test_timer(() => {
    feeds += 1
    0
  })
  ignore(timer.wait(-1, 5000L, 0L))
  assert_eq(feeds, 1)
  for now in [10000L, 15000L, 20000L] {
    assert_eq(timer.wait(-1, now, 0L), 5000)
    assert_true(timer.state is Stalled)
  }
  assert_eq(feeds, 1)
  ignore(timer.wait(-1, 25000L, 24900L))
  assert_eq(feeds, 2)
  assert_true(timer.state is Feeding)
}

///|
test "invalid timestamps and failed keepalives never cause a tight loop" {
  let mut calls = 0
  let timer = test_timer(() => {
    calls += 1
    if calls == 1 {
      5
    } else {
      0
    }
  })
  ignore(timer.wait(-1, 5000L, -1L))
  ignore(timer.wait(-1, 10000L, 10001L))
  assert_true(timer.state is Stalled)
  assert_eq(calls, 0)
  assert_eq(timer.wait(-1, 15000L, 15000L), 5000)
  assert_true(timer.state is Failed(5))
  assert_eq(timer.wait(-1, 15001L, 15001L), 4999)
  assert_eq(calls, 1)
  assert_eq(timer.wait(-1, 20000L, 20000L), 5000)
  assert_true(timer.state is Feeding)
  assert_eq(calls, 2)
}
