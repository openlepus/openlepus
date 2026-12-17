///|
fn journal(n : Int32) -> @model.Journal? {
  Some({
    manager: None,
    network: Some({
      writer: Network,
      boot: "01234567-1234-4567-89ab-0123456789ab",
      generation: "12345678-1234-4567-89ab-0123456789ab",
      entries: [],
      evicted: 0,
      dropped: n,
      failures: 0,
      stale: false,
    }),
  })
}

///|
async test "one history reader serves slow and fast sockets without sampling state" {
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let mut reads = 0
      let mut active = 0
      let mut notify : () -> Unit = () => ()
      let stopped = @async.Cond()
      let hub = Hub(
        () => fail("unexpected state read"),
        history=() => {
          reads += 1
          journal(reads)
        },
        watch_history=changed => {
          active += 1
          defer {
            active -= 1
            stopped.signal()
          }
          notify = changed
          @async.Cond().wait()
        },
      )
      group.spawn_bg(no_wait=true, () => hub.run())
      let slow = hub.connect()
      let fast = hub.connect()
      defer slow.close()
      defer fast.close()
      @async.pause()
      assert_eq(reads, 0)
      slow.apply(WatchHistory(1UL))
      fast.apply(WatchHistory(2UL))
      assert_eq(fast.next(), History(2UL, journal(1)))
      assert_eq(active, 1)
      fast.apply(WatchHistory(2UL))
      for _ in 0..<1000 {
        notify()
      }
      assert_eq(fast.next(), History(2UL, journal(2)))
      assert_eq(slow.next(), History(1UL, journal(2)))
      assert_true(hub.readers.is_empty())
      assert_eq(fast.revision, 0UL)
      slow.apply(UnwatchHistory)
      notify()
      assert_eq(fast.next(), History(2UL, journal(3)))
      assert_true(slow.view is None)
      fast.close()
      stopped.wait()
      assert_eq(active, 0)
      assert_eq(reads, 3)
    })
  })
}

///|
async test "a blocked history read cannot delay refresh or cross a new view" {
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let started = @async.Cond()
      let proceed = @async.Cond()
      let mut reads = 0
      let hub = Hub(() => sample(7UL), interval_ms=30000, history=() => {
        reads += 1
        if reads == 1 {
          started.signal()
          proceed.wait()
        }
        journal(reads)
      })
      group.spawn_bg(no_wait=true, () => hub.run())
      let a = hub.connect()
      let b = hub.connect()
      defer a.close()
      defer b.close()
      a.apply(Subscribe([Uptime]))
      assert_eq(a.next(), Snapshot(1UL, uptime(7UL)))
      b.apply(WatchHistory(3UL))
      a.apply(WatchHistory(1UL))
      started.wait()
      a.apply(Refresh)
      assert_eq(a.next(), Snapshot(2UL, uptime(7UL)))
      a.apply(UnwatchHistory)
      a.apply(WatchHistory(2UL))
      proceed.signal()
      assert_eq(b.next(), History(3UL, journal(1)))
      assert_eq(a.next(), History(2UL, journal(2)))
      hub.publish(Failed)
      assert_eq(a.next(), Unavailable)
      hub.history.invalidate()
      assert_eq(a.next(), History(2UL, journal(3)))
      assert_true(a.mailbox.previous is None)
      hub.publish(Sample(sample(8UL), None))
      assert_eq(a.next(), Snapshot(3UL, uptime(8UL)))
    })
  })
}

///|
async test "network loss keeps latest progress live without a journal or snapshot" {
  @async.with_timeout(3000, () => {
    let hub = Hub(() => sample(0UL))
    let sub = hub.connect()
    defer sub.close()
    sub.apply(Subscribe([Network, Maintenance]))
    sub.apply(WatchHistory(1UL))
    hub.publish_maintenance(Writing(percent=45))
    hub.publish(Sample(sample(1UL), Some(network_sample())))
    assert_true(sub.next() is Snapshot(1UL, _))
    hub.publish(Sample(sample(2UL), None))
    assert_eq(sub.next(), Unavailable)
    for percent in 46..<90 {
      hub.publish_maintenance(Writing(percent~))
    }
    assert_eq(sub.next(), Progress(1UL, Writing(percent=89)))
    sub.apply(Refresh)
    @async.with_task_group(group => {
      group.spawn_bg(() => hub.publish_maintenance(Idle))
      assert_eq(sub.next(), Progress(1UL, Idle))
    })
    assert_eq(sub.revision, 1UL)
    assert_true(sub.mailbox.previous is None)
    hub.publish_maintenance(Idle)
    hub.publish(Failed)
    assert_eq(sub.next(), Unavailable)
    let view = sub.view.unwrap()
    view.pending = Some(History(1UL, None))
    assert_eq(sub.next(), History(1UL, None))
    hub.publish_maintenance(Verifying)
    hub.publish(Sample(sample(3UL), Some(network_sample())))
    assert_true(
      sub.next() is Snapshot(2UL, { maintenance: Some(Verifying), .. }),
    )
    hub.publish_maintenance(Idle)
    assert_true(sub.next() is Update(3UL, { maintenance: Some(Idle), .. }))
  })
}

///|
async test "only the current maintenance watch receives independent progress" {
  @async.with_timeout(3000, () => {
    let hub = Hub(() => sample(0UL))
    let legacy = hub.connect()
    let other = hub.connect()
    let sub = hub.connect()
    defer legacy.close()
    defer other.close()
    defer sub.close()
    legacy.apply(Subscribe([Uptime, Maintenance]))
    other.apply(Subscribe([Uptime]))
    other.apply(WatchHistory(1UL))
    sub.apply(Subscribe([Uptime, Maintenance]))
    sub.apply(WatchHistory(2UL))
    hub.publish(Failed)
    for reader in [legacy, other, sub] {
      assert_eq(reader.next(), Unavailable)
    }
    hub.publish_maintenance(Receiving)
    hub.publish(Failed)
    assert_eq(legacy.next(), Unavailable)
    assert_eq(other.next(), Unavailable)
    assert_eq(sub.next(), Progress(2UL, Receiving))
    sub.apply(UnwatchHistory)
    hub.publish_maintenance(Verifying)
    assert_eq(sub.next(), Unavailable)
    sub.apply(WatchHistory(3UL))
    assert_eq(sub.next(), Progress(3UL, Verifying))
    sub.apply(Unsubscribe([Maintenance]))
    hub.publish_maintenance(Restarting)
    assert_eq(sub.next(), Unavailable)
    hub.publish(Sample(sample(1UL), None))
    assert_eq(
      legacy.next(),
      Snapshot(1UL, { ..uptime(1UL), maintenance: Some(Restarting), }),
    )
    assert_eq(sub.next(), Snapshot(1UL, uptime(1UL)))
  })
}

///|
async test "continuous failures, stages and journal updates all get turns" {
  @async.with_timeout(3000, () => {
    let hub = Hub(() => sample(0UL))
    let sub = hub.connect()
    defer sub.close()
    sub.apply(Subscribe([Network, Maintenance]))
    sub.apply(WatchHistory(4UL))
    let view = sub.view.unwrap()
    for percent in 1..<10 {
      hub.publish_maintenance(Writing(percent~))
      hub.publish(Sample(sample(1UL), None))
      view.pending = Some(History(4UL, None))
      assert_eq(sub.next(), Unavailable)
      hub.publish(Sample(sample(2UL), None))
      assert_eq(sub.next(), History(4UL, None))
      view.pending = Some(History(4UL, journal(percent)))
      assert_eq(sub.next(), Progress(4UL, Writing(percent~)))
      assert_eq(sub.next(), History(4UL, journal(percent)))
    }
    assert_eq(sub.revision, 0UL)
  })
}
