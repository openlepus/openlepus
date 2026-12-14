///|
fn sample(seconds : UInt64, free~ : UInt64 = 3UL) -> @model.SystemStatus {
  {
    hostname: "demo",
    uptime_seconds: seconds,
    memory_total_bytes: 8UL,
    memory_available_bytes: free,
  }
}

///|
fn uptime(seconds : UInt64) -> @model.Values {
  {
    hostname: None,
    uptime_seconds: Some(seconds),
    network: None,
    memory: None,
  }
}

///|
async test "topics are idempotent, refresh and selection changes resnapshot" {
  @async.with_timeout(2000, () => {
    let hub = Hub(() => sample(0UL))
    let sub = hub.connect()
    defer sub.close()
    sub.apply(Refresh)
    sub.apply(Subscribe([Uptime, Uptime]))
    hub.publish(Sample(sample(1UL), None))
    assert_eq(sub.next(), Snapshot(1UL, uptime(1UL)))
    sub.apply(Subscribe([Uptime]))
    sub.apply(Unsubscribe([Hostname]))
    assert_true(sub.mailbox.pending is Waiting)
    hub.publish(Sample(sample(1UL, free=1UL), None))
    assert_eq(sub.next(), Heartbeat)
    sub.apply(Subscribe([Hostname]))
    let both = { ..uptime(1UL), hostname: Some("demo"), }
    assert_eq(sub.next(), Snapshot(2UL, both))
    sub.apply(Refresh)
    assert_eq(sub.next(), Snapshot(3UL, both))
    hub.publish(Sample(sample(2UL), None))
    assert_eq(sub.next(), Update(4UL, uptime(2UL)))
    hub.publish(Sample(sample(3UL), None))
    sub.apply(Unsubscribe([Hostname]))
    assert_eq(sub.next(), Snapshot(5UL, uptime(3UL)))
    hub.publish(Sample(sample(4UL), None))
    sub.apply(Unsubscribe([Uptime]))
    assert_true(sub.mailbox.pending is Waiting)
    assert_true(hub.readers.is_empty())
  })
}

///|
async test "slow readers coalesce relative to the last delivered sample" {
  @async.with_timeout(2000, () => {
    let hub = Hub(() => sample(0UL))
    let slow = hub.connect()
    defer slow.close()
    let fast = hub.connect()
    defer fast.close()
    slow.apply(Subscribe([Hostname, Uptime, Memory]))
    fast.apply(Subscribe([Uptime]))
    hub.publish(Sample(sample(1UL), None))
    assert_eq(fast.next(), Snapshot(1UL, uptime(1UL)))
    hub.publish(Sample(sample(2UL), None))
    assert_eq(fast.next(), Update(2UL, uptime(2UL)))
    let full : @model.Values = {
      hostname: Some("demo"),
      uptime_seconds: Some(2UL),
      network: None,
      memory: Some({ total_bytes: 8UL, available_bytes: 3UL, }),
    }
    assert_eq(slow.next(), Snapshot(1UL, full))
    for i in 3..<=100 {
      hub.publish(Sample(sample(i.to_uint64(), free=1UL), None))
      assert_eq(fast.next(), Update(i.to_uint64(), uptime(i.to_uint64())))
    }
    let changed = {
      ..uptime(100UL),
      network: None,
      memory: Some({ total_bytes: 8UL, available_bytes: 1UL, }),
    }
    assert_eq(slow.next(), Update(2UL, changed))
    hub.publish(Failed)
    assert_eq(fast.next(), Unavailable)
    hub.publish(Sample(sample(2UL), None))
    assert_eq(fast.next(), Snapshot(101UL, uptime(2UL)))
    assert_eq(slow.next(), Snapshot(3UL, full))
  })
}

///|
async test "one collector follows demand, shares samples and recovers" {
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let mut calls = 0
      let hub = Hub(
        () => {
          calls += 1
          if calls == 2 {
            raise Failure("sample unavailable")
          }
          sample(calls.to_uint64())
        },
        interval_ms=20,
      )
      group.spawn_bg(no_wait=true) <| () => { hub.run() }
      let first = hub.connect()
      let second = hub.connect()
      @async.sleep(40)
      assert_eq(calls, 0)
      first.apply(Subscribe([Uptime]))
      assert_eq(first.next(), Snapshot(1UL, uptime(1UL)))
      second.apply(Subscribe([Uptime]))
      assert_eq(second.next(), Snapshot(1UL, uptime(1UL)))
      assert_eq(calls, 1)
      assert_eq(first.next(), Unavailable)
      assert_eq(second.next(), Unavailable)
      first.close()
      first.close()
      assert_eq(second.next(), Snapshot(2UL, uptime(3UL)))
      second.apply(Unsubscribe([Uptime]))
      @async.sleep(50)
      assert_eq(calls, 3)
      second.apply(Subscribe([Uptime]))
      assert_eq(second.next(), Snapshot(3UL, uptime(4UL)))
      second.close()
      @async.sleep(50)
      assert_eq(calls, 4)
    })
  })
}

///|
async test "disconnect cancels an in-flight sample before reconnecting" {
  @async.with_timeout(1000, () => {
    @async.with_task_group(group => {
      let started = @async.Cond()
      let mut calls = 0
      let mut stopped = false
      let hub = Hub(
        () => {
          calls += 1
          if calls == 1 {
            defer {
              stopped = true
            }
            started.signal()
            @async.sleep(5000)
          }
          sample(calls.to_uint64())
        },
        interval_ms=5000,
      )
      group.spawn_bg(no_wait=true) <| () => { hub.run() }
      let first = hub.connect()
      first.apply(Subscribe([Uptime]))
      started.wait()
      first.close()
      let next = hub.connect()
      defer next.close()
      next.apply(Subscribe([Uptime]))
      assert_eq(next.next(), Snapshot(1UL, uptime(2UL)))
      assert_true(stopped)
    })
  })
}

///|
async test "invalid or timed out readings are not partially published" {
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let mut calls = 0
      let hub = Hub(
        () => {
          calls += 1
          match calls {
            1 => sample(1UL, free=9UL)
            2 => { ..sample(2UL), hostname: " ", }
            3 => {
              @async.sleep(5000)
              sample(3UL)
            }
            _ => sample(4UL)
          }
        },
        interval_ms=20,
      )
      group.spawn_bg(no_wait=true) <| () => { hub.run() }
      let sub = hub.connect()
      defer sub.close()
      sub.apply(Subscribe([Uptime]))
      assert_eq(sub.next(), Unavailable)
      assert_eq(sub.next(), Unavailable)
      assert_eq(sub.next(), Unavailable)
      assert_eq(sub.next(), Snapshot(1UL, uptime(4UL)))
    })
  })
}

///|
async test "network status is opt-in and link changes survive a frame round trip" {
  let hub = Hub(() => sample(0UL))
  let sub = hub.connect()
  defer sub.close()
  let port : @model.PortStatus = {
    address: "192.0.2.2/24",
    rx: "40",
    tx: "64",
  }
  let net : @model.NetworkSample = {
    wireless: None,
    release: None,
    slot: None,
    trial: false,
    wan: port,
    lan: { ..port, address: "10.42.0.1/24", },
    online: true,
    leases: [],
    settings: @model.Settings::initial(),
    deadline: 0,
  }
  sub.apply(Subscribe([Uptime]))
  hub.publish(Sample(sample(1UL), Some(net)))
  assert_eq(sub.next(), Snapshot(1UL, uptime(1UL)))
  sub.apply(Subscribe([Network]))
  let snapshot = sub.next()
  assert_eq(@model.decode_frame(snapshot.encode()), snapshot)
  hub.publish(Sample(sample(1UL), Some(net)))
  assert_eq(sub.next(), Heartbeat)
  hub.publish(Sample(sample(1UL), Some({ ..net, online: false, })))
  guard sub.next()
    is Update(
      3UL,
      { network: Some({ online: false, .. }), uptime_seconds: None, .. },
    ) else {
    fail("missing network change")
  }
}

///|
async test "metrics count ticks once and stale completions cannot wake a fresh subscriber" {
  @async.with_timeout(2000, () => {
    let hub = Hub(() => sample(0UL))
    let a = hub.connect()
    let b = hub.connect()
    a.apply(Subscribe([Uptime]))
    b.apply(Subscribe([Uptime]))
    let epoch = hub.runtime.snapshot().epoch
    hub.publish(Sample(sample(1UL), None))
    assert_eq(a.next(), Snapshot(1UL, uptime(1UL)))
    assert_eq(b.next(), Snapshot(1UL, uptime(1UL)))
    assert_eq(hub.metrics().published, 1UL)
    hub.publish(Failed)
    assert_eq(a.next(), Unavailable)
    assert_eq(hub.metrics().failures, 1UL)
    hub.publish(Sample(sample(2UL), None))
    assert_eq(hub.runtime.snapshot().event, Recovered)
    // The slow reader skipped the failure but must still resynchronize.
    assert_eq(b.next(), Snapshot(2UL, uptime(2UL)))
    a.close()
    assert_true(hub.runtime.snapshot().running)
    b.close()
    assert_false(hub.runtime.snapshot().running)
    let c = hub.connect()
    defer c.close()
    c.apply(Subscribe([Uptime]))
    hub.publish(Sample(sample(3UL), None), epoch~)
    assert_true(c.mailbox.pending is Waiting)
    assert_eq(hub.metrics().published, 2UL)
    hub.publish(Sample(sample(4UL), None))
    assert_eq(c.next(), Snapshot(1UL, uptime(4UL)))
    assert_eq(hub.metrics().published, 3UL)
  })
}
