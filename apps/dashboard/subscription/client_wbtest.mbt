///|
let initial : @model.Values = {
  hostname: Some("demo"),
  uptime_seconds: Some(41UL),
  network: None,
  maintenance: None,
  memory: Some({ total_bytes: 8589934592UL, available_bytes: 6442450944UL, }),
}

///|
let delta : @model.Values = {
  hostname: None,
  uptime_seconds: Some(42UL),
  network: None,
  maintenance: None,
  memory: None,
}

///|
fn connected(events : Array[Effect]) -> Client {
  let client = Client::new(event => events.push(event))
  client.subscribe([Hostname, Uptime, Memory])
  events.clear()
  client
}

///|
test "topics are deduplicated and the final cancellation stops the feed" {
  let events = []
  let client = Client::new(e => events.push(e))
  client.subscribe([Hostname, Hostname])
  client.subscribe([Hostname])
  guard events is [SetTimer(_, 5000), Observe(1, body)] else {
    fail("duplicate request")
  }
  assert_eq(@model.Selection::decode(body).topics, [Hostname])
  events.clear()
  client.subscribe([Uptime])
  guard events is [Close, Reselecting, SetTimer(_, 5000), Observe(2, next)] else {
    fail("missing replacement")
  }
  assert_eq(@model.Selection::decode(next).topics, [Hostname, Uptime])
  let timer = client.timer
  events.clear()
  client.unsubscribe([Memory])
  client.unsubscribe([Hostname, Uptime])
  client.ended(2, false)
  client.timeout(timer)
  assert_true(events is [SetTimer(_, 0), Close])
  assert_true(client.phase is Idle)
}

///|
test "history cannot revive readings, move a deadline or satisfy a refresh" {
  let events = []
  let client = connected(events)
  client.message(1, @model.Frame::Snapshot(1UL, initial).encode())
  client.watch_history(true)
  client.watch_history(true)
  assert_eq(client.session, 2)
  client.refresh()
  let timer = client.timer
  events.clear()
  let journal : @model.Journal = {
    manager: None,
    network: Some({
      writer: Network,
      boot: "01234567-1234-4567-89ab-0123456789ab",
      generation: "12345678-1234-4567-89ab-0123456789ab",
      entries: [],
      evicted: 0,
      dropped: 0,
      failures: 0,
      stale: false,
    }),
  }
  let history = @model.Frame::History(1UL, Some(journal)).encode()
  client.message(3, history)
  assert_true(events is [History(Some(_))])
  assert_true(client.is_refreshing())
  assert_eq(client.timer, timer)
  assert_eq(client.sample, None)
  assert_eq(client.revision, 0UL)
  client.message(3, @model.Frame::Unavailable.encode())
  events.clear()
  let deadline = client.timer
  client.message(3, history)
  assert_true(events is [History(Some(_))])
  assert_eq(client.sample, None)
  assert_eq(client.timer, deadline)
  client.timeout(deadline)
  assert_true(
    events is [.., Close, Changed(None), History(None), SetTimer(_, 500)],
  )
}

///|
test "only the current maintenance selection receives outage progress without renewing freshness" {
  let effects = []
  let client = Client::new(e => effects.push(e))
  client.watch_history(true)
  client.subscribe([Uptime])
  let first = @model.Frame::Progress(1UL, Verifying).encode()
  let second = @model.Frame::Progress(2UL, Verifying).encode()
  client.message(1, @model.Frame::Unavailable.encode())
  effects.clear()
  client.message(1, first)
  assert_true(effects.is_empty())
  client.subscribe([Maintenance])
  client.watch_history(false)
  client.watch_history(true)
  let id = client.session
  effects.clear()
  client.message(id, second)
  assert_true(effects.is_empty())
  client.message(id, @model.Frame::Unavailable.encode())
  let timer = client.timer
  effects.clear()
  client.message(id - 1, second)
  client.message(id, first)
  client.message(id, second)
  assert_true(effects is [Progress(Verifying)])
  assert_eq(client.timer, timer)
  assert_eq(client.sample, None)
  client.message(id, @model.Frame::Update(1UL, delta).encode())
  assert_true(client.phase is Retrying)
}

///|
test "closing and reopening history fences prior replies across reconnects" {
  let events = []
  let client = connected(events)
  client.watch_history(true)
  client.watch_history(false)
  client.watch_history(true)
  client.ended(4, false)
  client.timeout(client.timer)
  guard events is [.., Observe(5, body)] else { fail("missing retry") }
  assert_eq(@model.Selection::decode(body).watch, Some(2UL))
  events.clear()
  client.message(4, @model.Frame::History(2UL, None).encode())
  client.message(5, @model.Frame::History(1UL, None).encode())
  assert_true(events.is_empty())
  client.message(5, @model.Frame::History(2UL, None).encode())
  client.message(5, @model.Frame::Snapshot(1UL, initial).encode())
  assert_true(events is [History(None), SetTimer(_, 5000), Changed(Some(_))])
}

///|
test "only a rejected selection with a pending history request suspends history" {
  let events = []
  let client = connected(events)
  client.watch_history(true)
  client.message(2, @model.Frame::History(1UL, None).encode())
  client.ended(2, true)
  assert_false(client.history_disabled)
  client.timeout(client.timer)
  client.ended(3, true)
  assert_true(client.history_disabled)
  client.timeout(client.timer)
  client.watch_history(true)
  guard events is [.., Observe(4, body)] else {
    fail("missing state-only retry")
  }
  assert_eq(@model.Selection::decode(body).watch, None)
  client.message(4, @model.Frame::Snapshot(1UL, initial).encode())
  assert_eq(client.sample, Some(initial))
}

///|
test "unavailable requires a new snapshot even if a baseline existed" {
  let events = []
  let client = connected(events)
  client.message(1, @model.Frame::Snapshot(1UL, initial).encode())
  client.message(1, @model.Frame::Unavailable.encode())
  assert_true(client.sample is None)
  client.message(1, @model.Frame::Snapshot(2UL, initial).encode())
  assert_true(client.sample == Some(initial))
  client.message(1, @model.Frame::Unavailable.encode())
  client.message(1, @model.Frame::Update(3UL, delta).encode())
  assert_true(client.sample is None)
}

///|
test "malformed, incomplete, repeated or skipped revisions cannot refresh a sample" {
  for
    bad in [
      "{",
      @model.Frame::Snapshot(2UL, delta).encode(),
      @model.Frame::Update(1UL, delta).encode(),
      @model.Frame::Update(3UL, delta).encode(),
    ] {
    let events = []
    let client = connected(events)
    client.message(1, @model.Frame::Snapshot(1UL, initial).encode())
    events.clear()
    client.message(1, bad)
    assert_true(events is [.., Close, Changed(None), SetTimer(_, 500)])
    client.message(1, @model.Frame::Snapshot(2UL, initial).encode())
    assert_true(client.sample is None)
  }
}

///|
test "heartbeat postpones the silence deadline and reconnection restores subscriptions" {
  let events = []
  let client = connected(events)
  client.message(1, @model.Frame::Snapshot(1UL, initial).encode())
  events.clear()
  let old = client.timer
  client.message(1, @model.Frame::Heartbeat.encode())
  client.timeout(old)
  assert_true(events is [SetTimer(_, 5000)])
  client.timeout(client.timer)
  assert_true(events is [.., Close, Changed(None), SetTimer(_, 500)])
  client.unsubscribe([Memory])
  client.timeout(client.timer)
  guard events is [.., SetTimer(_, 5000), Observe(2, cmd)] else {
    fail("missing reconnect")
  }
  assert_eq(@model.Selection::decode(cmd).topics, [Hostname, Uptime])
  events.clear()
  client.disconnected(1)
  client.message(1, @model.Frame::Snapshot(2UL, initial).encode())
  assert_true(events.is_empty())
  let next = { ..initial, memory: None, }
  client.message(2, @model.Frame::Snapshot(1UL, next).encode())
  assert_true(client.sample == Some(next))
}

///|
test "connection attempts time out and backoff is bounded and cancellable" {
  let events = []
  let client = Client::new(e => events.push(e))
  client.subscribe([Hostname])
  for expected in [500, 1000, 2000, 4000, 4000] {
    client.timeout(client.timer)
    guard events is [.., SetTimer(_, ms)] else { fail("missing retry timer") }
    assert_eq(ms, expected)
    client.timeout(client.timer)
  }
  client.disconnected(client.session)
  let retry = client.timer
  client.unsubscribe([Hostname])
  events.clear()
  client.timeout(retry)
  assert_true(events.is_empty())
}

///|
test "heartbeats cannot replace an initial or requested snapshot" {
  let events = []
  let client = connected(events)
  let first = client.timer
  client.message(1, @model.Frame::Heartbeat.encode())
  client.timeout(first)
  assert_true(events is [Close, Changed(None), SetTimer(_, 500)])

  let next = connected(events)
  next.message(1, @model.Frame::Snapshot(1UL, initial).encode())
  next.refresh()
  let deadline = next.timer
  next.message(2, @model.Frame::Heartbeat.encode())
  next.message(1, @model.Frame::Update(2UL, delta).encode())
  assert_eq(next.timer, deadline)
  next.timeout(deadline)
  assert_true(events is [.., Close, Changed(None), SetTimer(_, 500)])
}

///|
test "an unavailable response ends a refresh and only a new snapshot restores it" {
  let events = []
  let client = connected(events)
  client.message(1, @model.Frame::Snapshot(1UL, initial).encode())
  client.refresh()
  let old = client.timer
  client.message(2, @model.Frame::Unavailable.encode())
  client.timeout(old)
  assert_false(client.is_refreshing())
  let deadline = client.timer
  client.message(2, @model.Frame::Heartbeat.encode())
  assert_eq(client.timer, deadline)
  client.message(2, @model.Frame::Snapshot(1UL, initial).encode())
  client.timeout(deadline)
  assert_true(client.sample == Some(initial))
}

///|
test "switch topics across old in-flight frames without rendering the old selection" {
  let events = []
  let client = connected(events)
  client.message(1, @model.Frame::Snapshot(1UL, initial).encode())
  client.unsubscribe([Memory])
  let deadline = client.timer
  events.clear()
  client.message(1, @model.Frame::Update(2UL, delta).encode())
  client.message(1, @model.Frame::Snapshot(3UL, initial).encode())
  client.message(1, @model.Frame::Heartbeat.encode())
  assert_true(events.is_empty())
  let pair = { ..initial, memory: None, }
  client.message(2, @model.Frame::Snapshot(1UL, pair).encode())
  client.timeout(deadline)
  assert_true(client.sample == Some(pair))
  client.subscribe([Memory])
  client.message(1, @model.Frame::Update(5UL, delta).encode())
  client.message(3, @model.Frame::Snapshot(1UL, initial).encode())
  assert_true(client.sample == Some(initial))
  client.message(3, @model.Frame::Snapshot(2UL, pair).encode())
  assert_true(events is [.., Close, Changed(None), SetTimer(_, 500)])
}

///|
test "initial subscription rejects deltas and wrong snapshot coverage immediately" {
  for
    frame in [
      @model.Frame::Update(1UL, initial),
      @model.Frame::Snapshot(1UL, delta),
    ] {
    let events = []
    let client = connected(events)
    client.message(1, frame.encode())
    assert_true(events is [Close, Changed(None), SetTimer(_, 500)])
  }
}

///|
test "a maintenance event merges independently of the device clock" {
  let events = []
  let client = Client::new(event => events.push(event))
  client.subscribe([Uptime, Maintenance])
  let base = { ..delta, maintenance: Some(Idle), }
  client.message(1, @model.Frame::Snapshot(1UL, base).encode())
  let progress = {
    ..delta,
    uptime_seconds: None,
    maintenance: Some(Writing(percent=35)),
  }
  client.message(1, @model.Frame::Update(2UL, progress).encode())
  assert_true(
    client.sample == Some({ ..base, maintenance: progress.maintenance, }),
  )
  let tick = { ..delta, uptime_seconds: Some(43UL), }
  client.message(1, @model.Frame::Update(3UL, tick).encode())
  assert_true(
    client.sample == Some({ ..tick, maintenance: progress.maintenance, }),
  )
  client.message(1, @model.Frame::Snapshot(4UL, tick).encode())
  assert_true(events is [.., Close, Changed(None), SetTimer(_, 500)])
}

///|
test "a maintenance-only subscription rejects unsolicited host readings" {
  let events = []
  let client = Client::new(event => events.push(event))
  client.subscribe([Maintenance])
  let stage = { ..delta, uptime_seconds: None, maintenance: Some(Verifying), }
  client.message(1, @model.Frame::Snapshot(1UL, stage).encode())
  assert_true(client.sample == Some(stage))
  client.message(1, @model.Frame::Update(2UL, delta).encode())
  assert_true(events is [.., Close, Changed(None), SetTimer(_, 500)])
}

///|
test "fragmented snapshots and comment-only keepalives respect freshness" {
  let events = []
  let client = Client::new(e => events.push(e))
  client.subscribe([Hostname, Uptime, Memory])
  guard events is [SetTimer(_, 5000), Observe(1, body)] else {
    fail("expected selection")
  }
  assert_eq(@model.Selection::decode(body), {
    topics: [Hostname, Uptime, Memory],
    watch: None,
  })
  let snapshot = @model.Frame::Snapshot(1UL, initial).encode()
  client.chunk(1, "data: " + snapshot + "\r")
  assert_eq(client.sample, None)
  client.chunk(1, "\n\r\n")
  assert_eq(client.sample, Some(initial))
  let deadline = client.timer
  events.clear()
  client.chunk(1, ": heartbeat\n\n")
  assert_eq(client.timer, deadline)
  assert_eq(client.sample, Some(initial))
  client.timeout(deadline)
  assert_true(client.phase is Retrying)
  assert_true(events.any(e => e is Changed(None)))
}

///|
test "a new selection revokes control before accepting data or history" {
  let events = []
  let client = Client::new(e => events.push(e))
  client.subscribe([Hostname, Uptime, Memory])
  let frame = "data: " + @model.Frame::Snapshot(1UL, initial).encode() + "\n\n"
  client.chunk(1, frame)
  events.clear()
  client.watch_history(true)
  guard events is [Close, Reselecting, SetTimer(_, 5000), Observe(2, body)] else {
    fail("expected resubscription")
  }
  assert_eq(@model.Selection::decode(body).watch, Some(1UL))
  client.chunk(1, frame)
  client.ended(1, true)
  assert_eq(client.sample, None)
  assert_true(client.watching)
  client.chunk(2, frame)
  assert_eq(client.sample, Some(initial))
  client.ended(2, false)
  assert_true(client.watching)
  client.timeout(client.timer)
  client.ended(client.session, true)
  assert_true(client.history_disabled)
  assert_false(client.watching)
}

///|
test "refresh coalesces until the next event snapshot" {
  let client = Client::new(_ => ())
  client.subscribe([Hostname, Uptime, Memory])
  let frame = "data: " + @model.Frame::Snapshot(1UL, initial).encode() + "\n\n"
  client.chunk(1, frame)
  client.refresh()
  client.refresh()
  assert_true(client.is_refreshing())
  assert_eq(client.session, 2)
  client.chunk(1, frame)
  assert_true(client.is_refreshing())
  client.chunk(2, frame)
  assert_false(client.is_refreshing())
}

///|
test "retries send only the selection and retire every callback from the previous subscription" {
  let events = []
  let client = connected(events)
  let snapshot = "data: " +
    @model.Frame::Snapshot(1UL, initial).encode() +
    "\n\n"
  let change = "data: " + @model.Frame::Update(2UL, delta).encode() + "\n\n"
  for id in 1..<=32 {
    client.chunk(id, snapshot)
    assert_eq(client.sample, Some(initial))
    let old_timer = client.timer
    events.clear()
    client.ended(id, false)
    guard events is [Close, Changed(None), SetTimer(retry, 500)] else {
      fail("loss did not revoke the reading")
    }
    events.clear()
    client.timeout(retry)
    guard events is [SetTimer(_, 5000), Observe(next, body)] else {
      fail("retry must only resubscribe")
    }
    assert_eq(next, id + 1)
    let selection : @model.Selection = {
      topics: [Hostname, Uptime, Memory],
      watch: None,
    }
    assert_eq(body, selection.encode())
    events.clear()
    client.timeout(old_timer)
    client.timeout(retry)
    client.chunk(id, snapshot + change)
    client.ended(id, true)
    assert_true(events.is_empty())
    assert_eq(client.sample, None)
    assert_eq(client.revision, 0UL)
  }
}

///|
test "a reentrant selection ignores trailing frames from the old stream" {
  let frame = "data: " + @model.Frame::Snapshot(1UL, initial).encode() + "\n\n"
  let mut owner : Client? = None
  let client = Client::new(effect => {
    if effect is Changed(Some(_)) && owner is Some(view) && view.session == 1 {
      view.watch_history(true)
      view.chunk(2, frame)
    }
  })
  owner = Some(client)
  client.subscribe([Hostname, Uptime, Memory])
  client.chunk(1, frame + "data: invalid\n\n")
  assert_eq(client.session, 2)
  assert_eq(client.sample, Some(initial))
  client.ended(2, false)
  assert_true(client.phase is Retrying)
  assert_eq(client.sample, None)
}

///|
test "changes during retry select only live topics and cancellation clears history" {
  let events = []
  let client = connected(events)
  client.watch_history(true)
  client.ended(client.session, false)
  let retry = client.timer
  events.clear()
  client.subscribe([Network])
  client.unsubscribe([Memory, Uptime])
  assert_true(events.is_empty())
  client.timeout(retry)
  guard events is [SetTimer(_, 5000), Observe(id, body)] else {
    fail("expected one replacement subscription")
  }
  assert_eq(@model.Selection::decode(body).topics, [Hostname, Network])
  events.clear()
  client.unsubscribe([Hostname, Network])
  client.timeout(client.timer)
  client.message(id, @model.Frame::Snapshot(1UL, initial).encode())
  assert_true(events is [SetTimer(_, 0), Close, History(None)])
  assert_true(client.phase is Idle)
}
