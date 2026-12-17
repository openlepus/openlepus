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
