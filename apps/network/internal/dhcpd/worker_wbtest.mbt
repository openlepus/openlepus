///|
async test "a short lease renews at T1 behind 45 discoveries without waiting for any check" {
  let pool = { ..test_pool(), last: 0x0a2a0096U, }
  let engine = @dhcp.Engine::start(
    @dhcp.Store::new(Lan, 64).unwrap(),
    pool,
    10UL,
  ).unwrap()
  let req = discover()
  assert_eq(engine.receive(10UL, req).unwrap().yiaddr, pool.first)
  assert_eq(engine.receive(10UL, select(pool)).unwrap().lease_seconds, Some(8U))
  let renew = { ..req, kind: Request, ciaddr: pool.first, xid: 99U, }
  let requests : @async.Queue[@dhcp.Request] = @async.Queue(kind=Blocking(0))
  let renewed : @async.Queue[Unit] = @async.Queue(kind=Blocking(1))
  let mut started = 0
  let mut stopped = 0
  let mut committed = false
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        serve(
          engine,
          clock=() => 14UL,
          receive=() => Datagram(Some(requests.get())),
          probe=_ => {
            started += 1
            defer {
              stopped += 1
            }
            @async.sleep(60000)
            fail("renewal waited on ARP")
          },
          checkpoint=(_, next, _) => {
            @async.pause()
            committed = next.leases[0].expires_at == 22UL
            true
          },
          send=reply => {
            let ack = reply.at(14UL).unwrap()
            assert_eq(ack.kind, Ack)
            assert_eq(
              reply.encode(14UL).unwrap().ipv4[28:],
              @dhcp.encode(pool.network, renew, ack).payload[:],
            )
            assert_true(committed)
            assert_true(renewed.try_put(()))
          },
        )
      })
      for i in 1..<=45 {
        requests.put({
          ..req,
          chaddr: Bytes::from_array([2, 0, 0, 0, 0, i.to_byte()]),
        })
      }
      requests.put(renew)
      renewed.get()
      assert_eq(started, @dhcp.MAX_CHECKS)
      assert_eq(stopped, 0)
      let counts = engine.snapshot().unwrap().counts
      assert_eq(counts.available, counts.total - @dhcp.MAX_CHECKS - 1)
      assert_eq(counts.offered, 0)
    })
  })
  assert_eq(stopped, started)
  assert_false(engine.current())
}

///|
async test "stopping during an alternative check retains the first conflict on disk" {
  let root = @fs.tmpdir(prefix="arp-alternative")
  defer @fs.remove(root, recursive=true)
  let volume = test_volume(root)
  let pool = test_pool()
  let engine = restart(volume, pool, 10UL)
  let requests : @async.Queue[Input] = @async.Queue(kind=Blocking(1))
  requests.put(Datagram(Some(discover())))
  let alternative : @async.Queue[Unit] = @async.Queue(kind=Blocking(1))
  let mut started = 0
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        serve(
          engine,
          clock=() => 11UL,
          receive=() => requests.get(),
          probe=_ => {
            started += 1
            if started == 1 {
              return Occupied
            }
            alternative.put(())
            @async.sleep(60000)
            fail("alternative survived shutdown")
          },
          checkpoint=(previous, next, now) => {
            volume.checkpoint(root, previous, next, now)
          },
          send=_ => fail("unexpected response"),
        )
      })
      alternative.get()
    })
  })
  assert_eq(started, 2)
  let replacement = restart(volume, pool, 12UL)
  defer replacement.stop()
  let state = replacement.snapshot().unwrap()
  assert_eq(state.conflicts, [{ address: pool.first, expires_at: 611UL, }])
  assert_eq(state.counts.offered, 0)
  assert_eq(state.counts.available, 3)
}

///|
async test "a failed checkpoint prevents both the next check and any pending reply" {
  for evidence in [@dhcp.Occupied, Silent] {
    let pool = test_pool()
    let engine = @dhcp.Engine::start(
      @dhcp.Store::new(Lan, 4).unwrap(),
      pool,
      10UL,
    ).unwrap()
    let requests : @async.Queue[Input] = @async.Queue(kind=Blocking(1))
    requests.put(Datagram(Some(discover())))
    let mut started = 0
    @async.with_timeout(2000, () => {
      serve(
        engine,
        clock=() => 11UL,
        receive=() => requests.get(),
        probe=_ => {
          started += 1
          @async.pause()
          evidence
        },
        checkpoint=(_, next, _) => {
          @async.pause()
          next.counts.offered == 0 && next.conflicts.is_empty()
        },
        send=_ => fail("uncommitted reply"),
      )
    })
    assert_eq(started, 1)
    assert_false(engine.current())
  }
}
