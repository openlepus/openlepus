///|
async test "a provider replacement resnapshots active network readers including reconnects during an event" {
  @async.with_timeout(2500, () => {
    @async.with_task_group(group => {
      let mut calls = 0
      let mut generation = 1UL
      let mut leases : Array[@model.Lease] = []
      let mut offered = 0
      let lease : @model.Lease = {
        name: "peer",
        mac: "02:00:00:00:00:ab",
        address: "10.42.0.100",
        expires: "150",
      }
      let started = @async.Cond()
      let unblock = @async.Cond()
      let checked = @async.Cond()
      let hub = Hub(
        () => sample(10UL),
        network=() => {
          calls += 1
          if calls == 3 {
            started.signal()
            unblock.wait()
          }
          if calls == 5 {
            checked.signal()
          }
          let bound = leases.length()
          let dhcp : @model.DhcpStatus = {
            storage: Ready,
            pool: Some({
              offered,
              bound,
              declined: 0,
              held: 0,
              available: 4 - bound - offered,
              total: 4,
            }),
          }
          Some({
            state: { ..network_sample(), leases, dhcp: Some(dhcp), },
            sample: None,
          })
        },
        network_generation=() => generation,
        interval_ms=30000,
      )
      group.spawn_bg(no_wait=true, () => hub.run())
      let host = hub.connect()
      defer host.close()
      host.apply(Subscribe([Uptime]))
      assert_eq(host.next(), Snapshot(1UL, uptime(10UL)))
      for _ in 0..<100 {
        hub.network_changed()
      }
      assert_eq(calls, 0)
      let fast = hub.connect()
      let slow = hub.connect()
      defer fast.close()
      defer slow.close()
      for reader in [fast, slow] {
        reader.apply(Subscribe([Network, Uptime]))
        assert_true(reader.next() is Snapshot(1UL, _))
      }
      assert_eq(calls, 1)
      leases = [lease]
      for _ in 0..<100 {
        hub.network_changed()
      }
      assert_true(
        fast.next() is Update(2UL, { network: Some({ leases: [_], .. }), .. }),
      )
      assert_eq(calls, 2)
      // The pending slow-reader update belongs to the retired process.
      // A generation change must be visible even if every row is equal.
      generation += 1UL
      hub.network_changed()
      let early = hub.connect()
      defer early.close()
      early.apply(Subscribe([Network]))
      assert_true(early.mailbox.pending is Waiting)
      started.wait()
      let late = hub.connect()
      defer late.close()
      late.apply(Subscribe([Network]))
      assert_true(late.mailbox.pending is Waiting)
      early.close()
      unblock.signal()
      for reader in [fast, slow, late] {
        guard reader.next() is Snapshot(_, { network: Some(net), .. }) else {
          fail("provider restart did not restore the full snapshot")
        }
        assert_eq(net.leases, [lease])
        assert_true(
          net.dhcp is Some({ pool: Some({ bound: 1, available: 3, .. }), .. }),
        )
      }
      assert_eq(calls, 3)
      leases = []
      hub.network_changed()
      assert_true(
        fast.next() is Update(_, { network: Some({ leases: [], .. }), .. }),
      )
      for _ in 0..<100 {
        hub.network_changed()
      }
      checked.wait()
      assert_eq(calls, 5)
      assert_true(fast.mailbox.pending is Waiting)
      assert_true(host.mailbox.pending is Waiting)
      // Offers change available capacity without adding client rows.
      offered = 1
      hub.network_changed()
      guard fast.next() is Update(_, { network: Some(fresh), .. }) else {
        fail("a pool-only change was dropped")
      }
      assert_true(fresh.leases.is_empty())
      assert_true(
        fresh.dhcp is Some({ pool: Some({ offered: 1, bound: 0, .. }), .. }),
      )
      fast.close()
      late.close()
      guard slow.next() is Update(_, { network: Some(retained), .. }) else {
        fail("a slow reader missed the latest pool")
      }
      assert_eq(retained, fresh)
      slow.close()
      hub.network_changed()
      assert_eq(calls, 6)
    })
  })
}

///|
async test "a lost hint reconciles the full lease set once per tick and never renews control" {
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let mut reads = 0
      let mut leases : Array[@model.Lease] = []
      let lease : @model.Lease = {
        name: "peer",
        mac: "02:00:00:00:00:ab",
        address: "10.42.0.100",
        expires: "150",
      }
      let hub = Hub(
        () => sample(20UL),
        network=() => {
          reads += 1
          Some({
            state: {
              ..network_sample(),
              leases,
              controller: Some(Stale),
              deadline: 63,
            },
            sample: None,
          })
        },
        interval_ms=40,
      )
      group.spawn_bg(no_wait=true, () => hub.run())
      let a = hub.connect()
      let b = hub.connect()
      defer a.close()
      defer b.close()
      @async.sleep(60)
      assert_eq(reads, 0)
      a.apply(Subscribe([Network]))
      b.apply(Subscribe([Network]))
      for reader in [a, b] {
        assert_true(
          reader.next()
          is Snapshot(_, { network: Some({ leases: [], .. }), .. }),
        )
      }
      leases = [lease]
      // No network_changed() call for either publication.
      for reader in [a, b] {
        assert_true(
          reader.next()
          is Update(
            _,
            {
              network: Some(
                { leases: [_], controller: Some(Stale), deadline: 63, .. },
              ),
              ..
            },
          ),
        )
      }
      assert_eq(reads, 2)
      b.close()
      leases = []
      assert_true(
        a.next() is Update(_, { network: Some({ leases: [], .. }), .. }),
      )
      assert_eq(reads, 3)
    })
  })
}
