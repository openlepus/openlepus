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
  // No ARP result arrives before shutdown. Only cancellation can release probes.
  let evidence : @async.Queue[@dhcp.Evidence] = @async.Queue(kind=Blocking(0))
  let mut now = 13UL
  let mut started = 0
  let mut stopped = 0
  let mut committed = false
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        serve(
          engine,
          clock=() => now,
          receive=() => Datagram(Some(requests.get())),
          probe=_ => {
            started += 1
            defer {
              stopped += 1
            }
            evidence.get()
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
      // Cross T1 with probes outstanding. Reusing the earlier clock reading
      // would persist expiry at 21 instead of 22.
      now = 14UL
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

///|
/// Park the writer on each side of the real checkpoint. The task group
/// cancels it at a rendezvous, without depending on a race with disk I/O.
async test "cancellation across the checkpoint never delivers a grant" {
  for committed in [false, true] {
    let root = @fs.tmpdir(prefix="grant-cancel")
    defer @fs.remove(root, recursive=true)
    let disk = test_volume(root)
    let pool = test_pool()
    let engine = restart(disk, pool, 10UL)
    assert_eq(engine.receive(10UL, discover()).unwrap().yiaddr, pool.first)
    let inbox : @async.Queue[Input] = @async.Queue(kind=Blocking(1))
    inbox.put(Datagram(Some(select(pool))))
    let paused : @async.Queue[Unit] = @async.Queue(kind=Blocking(1))
    let blocked : @async.Queue[Unit] = @async.Queue(kind=Blocking(0))
    let mut sent = 0
    @async.with_timeout(2000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(no_wait=true, () => {
          serve(
            engine,
            clock=() => 11UL,
            receive=() => inbox.get(),
            probe=_ => fail("unexpected probe"),
            checkpoint=(previous, next, now) => {
              assert_eq(next.leases[0].expires_at, 19UL)
              if committed {
                assert_true(disk.checkpoint(root, previous, next, now))
              }
              paused.put(())
              blocked.get()
              true
            },
            send=_ => sent += 1,
          )
        })
        paused.get()
      })
    })
    assert_false(engine.current())
    assert_eq(sent, 0)
    let replacement = restart(disk, pool, 12UL)
    defer replacement.stop()
    let leases = replacement.snapshot().unwrap().leases
    if committed {
      assert_eq(leases.length(), 1)
      assert_eq(leases[0].address, pool.first)
      assert_eq(leases[0].expires_at, 19UL)
    } else {
      assert_true(leases.is_empty())
    }
  }
}

///|
/// Inject failures through the actual filesystem calls. The first fails
/// before rename and can publish Failed. In the second the commit returns
/// but neither the report nor the failure marker can be written.
async test "the writer retires without sending after archive or report failure" {
  for fault in [None, Some(@rules.Save), Some(@rules.Report)] {
    let report = fault is Some(Report)
    let root = @fs.tmpdir(prefix="writer-failure")
    defer @fs.remove(root, recursive=true)
    let disk = test_volume(root)
    let pool = test_pool()
    let engine = restart(disk, pool, 10UL)
    ignore(engine.receive(10UL, discover()))
    let inbox : @async.Queue[Input] = @async.Queue(kind=Blocking(1))
    inbox.put(Datagram(Some(select(pool))))
    let runtime = if report { root + "/absent" } else { root }
    if fault is Some(Save) {
      let stage = root + "/" + ARCHIVE + ".tmp"
      @fs.mkdir(stage)
      @fs.write_text(stage + "/busy", "")
    }
    let mut checkpoints = 0
    let mut sent = 0
    let mut raised = false
    let mut allowed = false
    let finished : @async.Queue[Unit] = @async.Queue(kind=Blocking(1))
    @async.with_timeout(2000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(no_wait=true, () => {
          serve(
            engine,
            clock=() => 11UL,
            receive=() => inbox.get(),
            probe=_ => fail("unexpected probe"),
            checkpoint=(previous, next, now) => {
              checkpoints += 1
              assert_eq(next.leases.length(), 1)
              assert_eq(next.leases[0].address, pool.first)
              assert_eq(next.leases[0].chaddr, discover().chaddr)
              assert_eq(next.leases[0].expires_at, 19UL)
              errdefer {
                raised = true
              }
              allowed = disk.checkpoint(runtime, previous, next, now)
              allowed
            },
            send=reply => {
              sent += 1
              assert_true(allowed)
              let ack = reply.at(11UL).unwrap()
              assert_eq(ack.kind, Ack)
              assert_eq(ack.yiaddr, pool.first)
              assert_eq(ack.lease_seconds, Some(8U))
              assert_true(finished.try_put(()))
            },
          ) catch {
            _ if raised && !@async.is_being_cancelled() => ()
            err => raise err
          }
          finished.put(())
        })
        finished.get()
      })
    })
    assert_eq(checkpoints, 1)
    assert_eq(raised, report)
    assert_eq(allowed, fault is None)
    assert_eq(sent, if fault is None { 1 } else { 0 })
    assert_false(engine.current())
    let replacement = restart(disk, pool, 12UL)
    defer replacement.stop()
    let leases = replacement.snapshot().unwrap().leases
    if !(fault is Some(Save)) {
      assert_eq(leases.length(), 1)
      assert_eq(leases[0].expires_at, 19UL)
    } else {
      assert_eq(@fs.read_text(root + "/dhcp.storage"), "failed\n")
      assert_true(leases.is_empty())
    }
  }
}
