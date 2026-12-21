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
  client.opened(client.session)
  events.clear()
  client
}

///|
test "one session subscribes to a set and closes after the final cancellation" {
  let events = []
  let client = Client::new(event => events.push(event))
  client.subscribe([Hostname, Hostname])
  client.subscribe([Hostname, Uptime])
  assert_true(events is [SetTimer(_, 5000), Open(1)])
  events.clear()
  client.opened(1)
  guard events is [SetTimer(_, 5000), Send(cmd)] else {
    fail("missing subscription")
  }
  assert_true(@model.decode_command(cmd) == Subscribe([Hostname, Uptime]))
  events.clear()
  client.subscribe([Uptime])
  client.unsubscribe([Memory])
  assert_true(events.is_empty())
  client.subscribe([Memory])
  client.unsubscribe([Memory, Hostname, Hostname])
  guard events
    is [SetTimer(_, 5000), Send(add), SetTimer(_, 5000), Send(remove)] else {
    fail("expected subscription changes")
  }
  assert_true(@model.decode_command(add) == Subscribe([Memory]))
  assert_true(@model.decode_command(remove) == Unsubscribe([Hostname, Memory]))
  client.message(1, @model.Frame::Snapshot(1UL, delta).encode())
  assert_true(client.sample == Some(delta))
  events.clear()
  let token = client.timer
  client.unsubscribe([Uptime])
  client.timeout(token)
  client.disconnected(1)
  assert_true(events is [Send(_), SetTimer(_, 0), Close])
}

///|
test "refresh uses the current session and coalesces until a full snapshot" {
  let events = []
  let client = connected(events)
  client.message(1, @model.Frame::Snapshot(1UL, initial).encode())
  events.clear()
  client.refresh()
  client.refresh()
  guard events is [SetTimer(_, 5000), Send(cmd)] else {
    fail("expected a single request")
  }
  assert_true(@model.decode_command(cmd) is Refresh)
  client.message(1, @model.Frame::Update(2UL, delta).encode())
  assert_true(client.sample == Some({ ..initial, uptime_seconds: Some(42UL), }))
  assert_true(client.is_refreshing())
  client.message(1, @model.Frame::Snapshot(3UL, initial).encode())
  assert_false(client.is_refreshing())
  assert_true(client.sample == Some(initial))
}

///|
test "history cannot revive readings, move a deadline or satisfy a refresh" {
  let events = []
  let client = connected(events)
  client.message(1, @model.Frame::Snapshot(1UL, initial).encode())
  client.refresh()
  let timer = client.timer
  events.clear()
  client.watch_history(true)
  client.watch_history(true)
  guard events is [Send(command)] else { fail("expected one watch") }
  assert_eq(@model.decode_command(command), WatchHistory(1UL))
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
  client.message(1, history)
  assert_true(events is [Send(_), History(Some(_))])
  assert_true(client.is_refreshing())
  assert_eq(client.timer, timer)
  assert_eq(client.sample, Some(initial))
  assert_eq(client.revision, 1UL)
  client.message(1, @model.Frame::Unavailable.encode())
  events.clear()
  let deadline = client.timer
  client.message(1, history)
  assert_true(events is [History(Some(_))])
  assert_eq(client.sample, None)
  assert_eq(client.timer, deadline)
  client.timeout(deadline)
  assert_true(
    events is [.., Close, Changed(None), History(None), SetTimer(_, 500)],
  )
}

///|
test "progress during an outage cannot establish a delta baseline or renew a refresh" {
  let events = []
  let client = Client::new(event => events.push(event))
  client.subscribe([Uptime, Maintenance])
  client.opened(1)
  client.watch_history(true)
  let sample = { ..delta, maintenance: Some(Idle), }
  client.message(1, @model.Frame::Snapshot(1UL, sample).encode())
  let progress = @model.Frame::Progress(1UL, Writing(percent=45)).encode()
  events.clear()
  client.message(1, progress)
  assert_true(events.is_empty())
  client.message(1, @model.Frame::Unavailable.encode())
  client.refresh()
  events.clear()
  let timer = client.timer
  client.message(1, progress)
  assert_true(events is [Progress(Writing(percent~))] && percent == 45)
  assert_true(client.is_refreshing())
  assert_eq(client.sample, None)
  assert_eq(client.revision, 1UL)
  assert_eq(client.timer, timer)
  client.message(1, @model.Frame::Update(2UL, delta).encode())
  assert_true(
    events is [.., Close, Changed(None), History(None), SetTimer(_, 500)],
  )
}

///|
test "only the current watch, session and maintenance topic accept progress" {
  let events = []
  let client = Client::new(event => events.push(event))
  client.subscribe([Uptime])
  client.opened(1)
  client.watch_history(true)
  let first = @model.Frame::Progress(1UL, Verifying).encode()
  let second = @model.Frame::Progress(2UL, Verifying).encode()
  client.message(1, @model.Frame::Unavailable.encode())
  events.clear()
  client.message(1, first)
  assert_true(events.is_empty())
  client.subscribe([Maintenance])
  client.message(1, @model.Frame::Unavailable.encode())
  client.subscribe([Memory])
  client.watch_history(false)
  events.clear()
  client.message(1, first)
  client.watch_history(true)
  client.message(1, first)
  client.message(1, second)
  assert_true(events is [Send(_), Progress(Verifying)])
  client.disconnected(1)
  client.timeout(client.timer)
  client.opened(2)
  events.clear()
  client.message(2, second)
  assert_true(events.is_empty())
  client.message(2, @model.Frame::Unavailable.encode())
  events.clear()
  client.message(1, second)
  client.message(2, second)
  assert_true(events is [Progress(Verifying)])
}

///|
test "closing and reopening a history view rejects old windows across reconnects" {
  let events = []
  let client = connected(events)
  client.watch_history(true)
  events.clear()
  client.watch_history(false)
  client.message(1, @model.Frame::History(1UL, None).encode())
  client.watch_history(true)
  client.message(1, @model.Frame::History(1UL, None).encode())
  guard events is [Send(cancel), Send(watch)] else { fail("unexpected change") }
  assert_eq(@model.decode_command(cancel), UnwatchHistory)
  assert_eq(@model.decode_command(watch), WatchHistory(2UL))
  client.disconnected(1)
  client.timeout(client.timer)
  events.clear()
  client.opened(2)
  guard events is [SetTimer(_, _), Send(state), Send(restored)] else {
    fail("missing selection on reconnect")
  }
  assert_eq(@model.decode_command(state), Subscribe([Hostname, Uptime, Memory]))
  assert_eq(restored, watch)
  events.clear()
  let frame = @model.Frame::History(2UL, None).encode()
  client.message(1, frame)
  assert_true(events.is_empty())
  client.message(2, frame)
  client.message(2, @model.Frame::Snapshot(1UL, initial).encode())
  assert_true(events is [History(None), SetTimer(_, _), Changed(Some(_))])
}

///|
test "only the current session's rejected watch disables history for this page" {
  let events = []
  let client = connected(events)
  client.watch_history(true)
  client.message(1, @model.Frame::History(1UL, None).encode())
  // An unavailable window still proves this session accepts the command.
  client.disconnected(1, invalid_command=true)
  client.timeout(client.timer)
  events.clear()
  client.opened(2)
  client.disconnected(1, invalid_command=true)
  guard events is [SetTimer(_, _), Send(_), Send(watch)] else {
    fail("a stale close or an acknowledged watch suppressed the next watch")
  }
  assert_eq(@model.decode_command(watch), WatchHistory(1UL))
  client.message(2, @model.Frame::Snapshot(1UL, initial).encode())
  events.clear()
  client.disconnected(2, invalid_command=true)
  assert_true(events is [Close, Changed(None), History(None), SetTimer(_, 500)])
  client.timeout(client.timer)
  events.clear()
  client.opened(3)
  client.watch_history(false)
  client.watch_history(true)
  client.message(3, @model.Frame::History(1UL, None).encode())
  guard events is [SetTimer(_, _), Send(cmd)] else {
    fail("a rejected history watch must not disrupt readings again")
  }
  assert_eq(@model.decode_command(cmd), Subscribe([Hostname, Uptime, Memory]))
  client.message(3, @model.Frame::Snapshot(1UL, initial).encode())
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
  client.opened(2)
  guard events is [.., Open(2), SetTimer(_, 5000), Send(cmd)] else {
    fail("missing reconnect")
  }
  assert_true(@model.decode_command(cmd) == Subscribe([Hostname, Uptime]))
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
  next.message(1, @model.Frame::Heartbeat.encode())
  next.message(1, @model.Frame::Update(2UL, delta).encode())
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
  client.message(1, @model.Frame::Unavailable.encode())
  client.timeout(old)
  assert_false(client.is_refreshing())
  let deadline = client.timer
  client.message(1, @model.Frame::Heartbeat.encode())
  assert_eq(client.timer, deadline)
  client.message(1, @model.Frame::Snapshot(2UL, initial).encode())
  client.timeout(deadline)
  assert_true(client.sample == Some(initial))
}

///|
test "switch topics across old in-flight frames without rendering or reconnecting" {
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
  client.message(1, @model.Frame::Snapshot(4UL, pair).encode())
  client.timeout(deadline)
  assert_true(client.sample == Some(pair))
  client.subscribe([Memory])
  client.message(1, @model.Frame::Update(5UL, delta).encode())
  client.message(1, @model.Frame::Snapshot(6UL, initial).encode())
  assert_true(client.sample == Some(initial))
  client.message(1, @model.Frame::Snapshot(7UL, pair).encode())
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
  client.opened(1)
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
  client.opened(1)
  let stage = { ..delta, uptime_seconds: None, maintenance: Some(Verifying), }
  client.message(1, @model.Frame::Snapshot(1UL, stage).encode())
  assert_true(client.sample == Some(stage))
  client.message(1, @model.Frame::Update(2UL, delta).encode())
  assert_true(events is [.., Close, Changed(None), SetTimer(_, 500)])
}

///|
test "event batches replace the delta baseline without extending freshness" {
  let events = []
  let client = Client::new(e => events.push(e), events=true)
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
  client.chunk(1, "event: batch-end\ndata: next\n\n")
  client.ended(1, false)
  assert_true(events is [NextBatch(2)])
  client.next_batch(2)
  assert_true(events is [NextBatch(2), Observe(2, _)])
  client.chunk(1, "data: " + snapshot + "\n\n")
  client.chunk(2, ": heartbeat\n\n")
  assert_eq(client.timer, deadline)
  assert_eq(client.sample, None)
  client.timeout(deadline)
  assert_true(client.phase is Retrying)
  assert_true(events.any(e => e is Changed(None)))
}

///|
test "a new selection revokes control before accepting data or history" {
  let events = []
  let client = Client::new(e => events.push(e), events=true)
  client.subscribe([Hostname, Uptime, Memory])
  let frame = "data: " + @model.Frame::Snapshot(1UL, initial).encode() + "\n\n"
  client.chunk(1, frame)
  events.clear()
  client.watch_history(true)
  guard events is [Close, Changed(None), SetTimer(_, 5000), Observe(2, body)] else {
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
test "a new batch must begin with a snapshot and never resume an old revision" {
  let client = Client::new(_ => (), events=true)
  client.subscribe([Hostname, Uptime, Memory])
  let frame = "data: " + @model.Frame::Snapshot(1UL, initial).encode() + "\n\n"
  client.chunk(1, frame + "event: batch-end\ndata: next\n\n")
  client.ended(1, false)
  client.next_batch(2)
  client.chunk(2, "data: " + @model.Frame::Update(2UL, delta).encode() + "\n\n")
  assert_true(client.phase is Retrying)
}

///|
test "refresh coalesces until the next event snapshot" {
  let client = Client::new(_ => (), events=true)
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
