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
    maintenance: None,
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
      maintenance: None,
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
fn network_sample() -> @model.NetworkSample {
  let port : @model.PortStatus = {
    address: "192.0.2.2/24",
    rx: "40",
    tx: "64",
  }
  {
    controller: Some(Current),
    wired_request: None,
    setup_lan: None,
    wireless_subnet: None,
    tf_operations: None,
    tf_build: None,
    boot_session: None,
    uplink: None,
    storage: None,
    wireless_request: None,
    health: Some([
      { service: LanDhcpDns, condition: Ready, at: Some(10UL), repairs: 0UL, },
    ]),
    wireless: None,
    release: None,
    slot: None,
    trial: false,
    wan: port,
    traffic: None,
    lan: { ..port, address: "10.42.0.1/24", },
    online: true,
    evidence: None,
    leases: [],
    dhcp: None,
    dns: None,
    settings: @model.Settings::initial(),
    deadline: 0,
    trial_id: None,
  }
}

///|
async test "network status is opt-in and link changes survive a frame round trip" {
  let hub = Hub(() => sample(0UL))
  let sub = hub.connect()
  defer sub.close()
  let net = network_sample()
  sub.apply(Subscribe([Uptime]))
  hub.publish(Sample(sample(1UL), Some(net)))
  assert_eq(sub.next(), Snapshot(1UL, uptime(1UL)))
  sub.apply(Subscribe([Network]))
  assert_true(sub.mailbox.pending is Waiting)
  hub.publish(Sample(sample(1UL), Some(net)))
  let snapshot = sub.next()
  assert_eq(@model.decode_frame(snapshot.encode()), snapshot)
  let old = snapshot.encode().replace(old="\"at\":\"10\",", new="")
  guard @model.decode_frame(old)
    is Snapshot(
      _,
      {
        network: Some(
          { health: Some([{ condition: Ready, at: None, .. }]), .. },
        ),
        ..
      },
    ) else {
    fail("an older snapshot should not acquire a new observation time")
  }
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
  let recovered = {
    ..net,
    online: false,
    health: Some([
      { service: LanDhcpDns, condition: Ready, at: Some(12UL), repairs: 1UL, },
    ]),
  }
  hub.publish(Sample(sample(1UL), Some(recovered)))
  let frame = sub.next()
  assert_eq(@model.decode_frame(frame.encode()), frame)
  guard frame is Update(4UL, { network: Some(value), uptime_seconds: None, .. }) else {
    fail(
      "a verified repair must reach readers even if the service is already ready",
    )
  }
  assert_eq(value, recovered)
}

///|
async test "loss of control stays observable on a live feed and recovery is a snapshot" {
  let net = network_sample()
  let hub = Hub(() => sample(1UL))
  let fast = hub.connect()
  let slow = hub.connect()
  defer slow.close()
  defer fast.close()
  for reader in [fast, slow] {
    reader.apply(Subscribe([Network, Uptime, Maintenance]))
  }
  hub.publish(Sample(sample(1UL), Some(net)))
  let first = fast.next()
  assert_eq(slow.next(), first)
  let stale = { ..net, controller: Some(Stale), }
  hub.publish(Sample(sample(1UL), Some(stale)))
  let loss = fast.next()
  guard loss is Update(2UL, { network: Some(last), .. }) else {
    fail("controller loss must not interrupt the connection")
  }
  assert_eq(last, stale)
  assert_eq(@model.decode_frame(loss.encode()), loss)
  hub.publish(Sample(sample(1UL), Some(stale)))
  assert_eq(fast.next(), Heartbeat)
  assert_eq(slow.next(), loss)
  let joined = hub.connect()
  defer joined.close()
  joined.apply(Subscribe([Network]))
  assert_true(
    joined.next()
    is Snapshot(_, { network: Some({ controller: Some(Stale), .. }), .. }),
  )
  hub.publish(Sample(sample(1UL), Some({ ..net, controller: None, })))
  assert_true(
    fast.next() is Update(3UL, { network: Some({ controller: None, .. }), .. }),
  )
  hub.publish(Sample(sample(1UL), Some(net)))
  for reader in [fast, slow] {
    guard reader.next() is Snapshot(_, values) else {
      fail("missing recovery snapshot")
    }
    assert_eq(values.network, Some(net))
    assert_eq(values.uptime_seconds, Some(1UL))
    assert_eq(values.maintenance, Some(Idle))
  }
}

///|
async test "network invalidations coalesce even during a read and never wake host readers" {
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let mut samples = 0
      let mut reads = 0
      let started = @async.Cond()
      let finish_read = @async.Cond()
      let net = network_sample()
      let hub = Hub(
        () => {
          samples += 1
          sample(samples.to_uint64())
        },
        network=() => {
          reads += 1
          if reads == 2 {
            started.signal()
            finish_read.wait()
          }
          Some({ state: { ..net, online: reads != 3, }, sample: None, })
        },
        interval_ms=30000,
      )
      group.spawn_bg(no_wait=true, () => hub.run())
      let host = hub.connect()
      defer host.close()
      host.apply(Subscribe([Uptime]))
      assert_eq(host.next(), Snapshot(1UL, uptime(1UL)))
      hub.network_changed()
      assert_eq(reads, 0)
      let sub = hub.connect()
      defer sub.close()
      sub.apply(Subscribe([Network]))
      assert_true(
        sub.next() is Snapshot(1UL, { network: Some({ online: true, .. }), .. }),
      )
      for _ in 0..<100 {
        hub.network_changed()
      }
      started.wait()
      for _ in 0..<100 {
        hub.network_changed()
      }
      finish_read.signal()
      assert_true(
        sub.next() is Update(2UL, { network: Some({ online: false, .. }), .. }),
      )
      assert_eq(reads, 3)
      assert_eq(samples, 1)
      assert_true(host.mailbox.pending is Waiting)
      sub.apply(Unsubscribe([Network]))
      hub.network_changed()
      sub.apply(Subscribe([Network]))
      assert_true(
        sub.next() is Snapshot(3UL, { network: Some({ online: true, .. }), .. }),
      )
      sub.apply(Unsubscribe([Network]))
      sub.apply(Subscribe([Network]))
      assert_true(
        sub.next() is Snapshot(4UL, { network: Some({ online: true, .. }), .. }),
      )
      assert_eq(reads, 5)
      assert_eq(samples, 1)
    })
  })
}

///|
async test "unavailable network readings reset only interested readers" {
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let mut net = Some(network_sample())
      let hub = Hub(
        () => sample(0UL),
        network=() => {
          net.map(state => @metrics.NetworkReading::{ state, sample: None, })
        },
        interval_ms=30000,
      )
      group.spawn_bg(no_wait=true, () => hub.run())
      let sub = hub.connect()
      defer sub.close()
      sub.apply(Subscribe([Network]))
      assert_true(sub.next() is Snapshot(1UL, _))
      net = None
      hub.network_changed()
      assert_eq(sub.next(), Unavailable)
      net = Some(network_sample())
      hub.network_changed()
      assert_true(sub.next() is Snapshot(2UL, _))
    })
  })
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

///|
async test "maintenance pushes survive pending polls, slow readers and fresh subscriptions" {
  @async.with_timeout(2000, () => {
    let hub = Hub(() => fail("unexpected host read"))
    hub.publish_maintenance(Receiving)
    let first = hub.connect()
    defer first.close()
    let host = hub.connect()
    defer host.close()
    first.apply(Subscribe([Uptime, Maintenance]))
    host.apply(Subscribe([Uptime]))
    hub.publish(Sample(sample(1UL), None))
    assert_eq(
      first.next(),
      Snapshot(1UL, { ..uptime(1UL), maintenance: Some(Receiving), }),
    )
    assert_eq(host.next(), Snapshot(1UL, uptime(1UL)))
    let second = hub.connect()
    defer second.close()
    let progress : @model.Values = {
      hostname: None,
      uptime_seconds: None,
      memory: None,
      network: None,
      maintenance: Some(Writing(percent=75)),
    }
    hub.publish_maintenance(Writing(percent=50))
    hub.publish_maintenance(Writing(percent=75))
    second.apply(Subscribe([Maintenance]))
    assert_eq(second.next(), Snapshot(1UL, progress))
    hub.collecting = true
    assert_eq(first.next(), Update(2UL, progress))
    hub.collecting = false
    assert_true(host.mailbox.pending is Waiting)
    hub.publish(Sample(sample(2UL), None))
    hub.publish_maintenance(Verifying)
    hub.publish_maintenance(Verifying)
    assert_eq(
      first.next(),
      Update(3UL, { ..uptime(2UL), maintenance: Some(Verifying), }),
    )
    assert_eq(host.next(), Update(2UL, uptime(2UL)))
    hub.publish_maintenance(Idle)
    assert_eq(
      second.next(),
      Update(2UL, { ..progress, maintenance: Some(Idle), }),
    )
    first.apply(Unsubscribe([Maintenance]))
    assert_eq(first.next(), Snapshot(4UL, uptime(2UL)))
    hub.publish_maintenance(Resetting)
    assert_true(first.mailbox.pending is Waiting)
  })
}

///|
async test "progress alone needs no kernel sample and survives a failed host observation" {
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let mut calls = 0
      let hub = Hub(
        () => {
          calls += 1
          raise Failure("unavailable host")
        },
        interval_ms=30000,
      )
      let observer = hub.connect()
      defer observer.close()
      observer.apply(Subscribe([Maintenance]))
      hub.publish_maintenance(Receiving)
      assert_true(
        observer.next() is Snapshot(1UL, { maintenance: Some(Receiving), .. }),
      )
      group.spawn_bg(no_wait=true, () => hub.run())
      assert_eq(observer.next(), Heartbeat)
      assert_eq(calls, 0)
      let host = hub.connect()
      defer host.close()
      host.apply(Subscribe([Uptime]))
      assert_eq(host.next(), Unavailable)
      assert_eq(calls, 1)
      hub.publish_maintenance(Verifying)
      assert_true(
        observer.next() is Update(2UL, { maintenance: Some(Verifying), .. }),
      )
      observer.apply(Refresh)
      assert_true(
        observer.next() is Snapshot(3UL, { maintenance: Some(Verifying), .. }),
      )
    })
  })
}

///|
async test "the shared sampler publishes one measured rate even across early events" {
  let mut ticks = 0
  let state = network_sample()
  let hub = Hub(() => sample(1UL), network=() => {
    ticks += 1
    let i = ticks.to_uint64()
    if ticks == 4 {
      return None
    }
    Some({
      state,
      sample: Some({ ifindex: 4, at_ms: 750UL * i, rx: 1500000UL * i, tx: 0UL, }),
    })
  })
  let fast = hub.connect()
  let slow = hub.connect()
  let writer = hub.connect()
  defer writer.close()
  defer slow.close()
  defer fast.close()
  writer.apply(Subscribe([Maintenance]))
  let config = hub.runtime.config()
  hub.publish(hub.collect(config))
  assert_eq(ticks, 0)
  fast.apply(Subscribe([Network]))
  slow.apply(Subscribe([Network]))
  hub.publish(hub.collect(config))
  assert_true(
    fast.next() is Snapshot(_, { network: Some({ traffic: None, .. }), .. }),
  )
  hub.publish(hub.collect(config))
  let frame = fast.next()
  assert_eq(@model.decode_frame(frame.encode()), frame)
  guard frame is Update(_, { network: Some({ traffic: Some(rate), .. }), .. }) else {
    fail("missing rate")
  }
  assert_eq(rate.interval_ms, 750UL)
  assert_eq(rate.download_bps, 16000000.0)
  assert_eq(rate.upload_bps, 0.0)
  hub.publish(hub.collect(config))
  let latest = fast.next()
  guard (latest, slow.next()) is (Update(_, a), Snapshot(_, b)) else {
    fail("both readers should have a rate")
  }
  assert_eq(a.network, b.network)
  assert_eq(ticks, 3)
  hub.publish(hub.collect(config))
  assert_eq(fast.next(), Unavailable)
  hub.publish(hub.collect(config))
  assert_true(
    fast.next() is Snapshot(_, { network: Some({ traffic: None, .. }), .. }),
  )
  slow.close()
  fast.apply(Unsubscribe([Network]))
  fast.apply(Subscribe([Network]))
  hub.publish(hub.collect(config))
  assert_true(
    fast.next() is Snapshot(_, { network: Some({ traffic: None, .. }), .. }),
  )
}

///|
async test "finite batches measure adjacent WAN counters without leaving a collector running" {
  let mut at = 0UL
  let mut index = 1
  let hub = Hub(() => sample(1UL), network=() => {
    Some({
      state: network_sample(),
      sample: Some({ ifindex: index, at_ms: at, rx: at, tx: 0UL, }),
    })
  })
  for
    (ms, device, batch, measured) in [
      (100UL, 1, true, false),
      (900UL, 1, true, true),
      (2900UL, 1, true, true),
      (4901UL, 1, true, false),
      (5600UL, 2, true, false),
      (6300UL, 2, true, true),
      (7000UL, 2, false, false),
      (7700UL, 2, true, false),
    ] {
    at = ms
    index = device
    let reader = hub.connect(batch~)
    reader.apply(Subscribe([Network]))
    hub.publish(hub.collect(hub.runtime.config()))
    guard reader.next() is Snapshot(1UL, { network: Some(net), .. }) else {
      fail("missing network observation")
    }
    assert_eq(net.traffic is Some(_), measured)
    if net.traffic is Some(rate) {
      assert_eq(rate.at_ms, ms)
      assert_eq(rate.download_bps, 8000.0)
    }
    reader.close()
    // A reader of unrelated topics must not discard the rate baseline.
    let other = hub.connect()
    other.apply(Subscribe([Maintenance]))
    other.close()
    assert_true(hub.readers.is_empty())
    assert_false(hub.wants_network())
  }
}

///|
test "restored control requires a new clock and maintenance baseline even when only the controller changed" {
  let hub = Hub(() => sample(20UL))
  let sub = hub.connect()
  defer sub.close()
  let net = network_sample()
  let current : @model.Values = {
    uptime_seconds: Some(20UL),
    maintenance: Some(Idle),
    network: Some(net),
    hostname: None,
    memory: None,
  }
  for controller in [None, Some(@model.ControllerState::Stale)] {
    let stale = { ..current, network: Some({ ..net, controller, }), }
    ignore(sub.deliver(stale))
    guard sub.deliver(current) is Snapshot(_, values) else {
      fail("restored control was delivered as a partial update")
    }
    assert_eq(values, current)
    assert_true(sub.deliver(current) is Heartbeat)
  }
}
