///|
/// Restore a dense table with one hole. Only that address belongs to the
/// new pool. The old promise may be anywhere in the sorted table.
fn check_move(
  n : Int32,
  old_slot : Int32,
  target : Int32,
  guard_second : Bool,
  by_id : Bool,
) -> Unit raise {
  let address = first_ip + target.reinterpret_as_uint()
  let pool = {
    ..boundary_pool,
    network: { ..boundary_pool.network, mask: 0xffff0000U, },
    first: address,
    last: address,
  }
  let req = {
    ..initial_discover,
    client_id: if by_id {
      Some(b"\x00old")
    } else {
      None
    },
  }
  let bindings : Array[Lease] = []
  for i in 0..<n {
    if i == target {
      continue
    }
    let mac = Bytes::from_array([2, 0, 0, 0, (i >> 8).to_byte(), i.to_byte()])
    bindings.push({
      address: first_ip + i.reinterpret_as_uint(),
      chaddr: if i == old_slot && req.client_id is None {
        req.chaddr
      } else {
        mac
      },
      client_id: if i == old_slot {
        req.client_id
      } else {
        None
      },
      expires_at: if i == old_slot {
        20UL
      } else {
        60UL
      },
      hostname: None,
    })
  }
  let store = Store::new(Lan, n, guard_second~).unwrap()
  assert_true(store.restore(bindings, 1UL))
  let now = if guard_second { 20UL } else { 19UL }
  let trace : Trace = {
    owners: Map([]),
    engine: Engine::start(store, pool, now).unwrap(),
  }
  let owner = trace.id(req.client())
  let offer = trace.packet(req, Discover(owner), direct=true)
  guard offer is Done(Some(ticket)) && ticket.at(now) is Some(proposal) else {
    fail("missing offer")
  }
  assert_eq(proposal.yiaddr, address)
  assert_eq(store.size, n)
  let prior = FixedArray::from_array(trace.view())
  let select = {
    ..req,
    kind: Request,
    requested: Some(address),
    server_id: Some(pool.network.server_id),
  }
  guard trace.packet(select, Grant(owner)) is Done(Some(pending)) &&
    pending.at(now) is Some(ack) else {
    fail("missing ACK")
  }
  assert_eq(ack.kind, Ack)
  assert_eq(ack.lease_seconds, Some(120U))
  let rows = FixedArray::from_array(trace.view())
  assert_true(rows[old_slot] is Held(20UL))
  let after = store.changes.length()
  assert_eq(
    store.changes[after - 2].event,
    Held(first_ip + old_slot.reinterpret_as_uint()),
  )
  assert_eq(store.changes[after - 1].event, Bound(address))
  assert_true(@audit.transfer(prior, rows, target, owner, now, now + 120UL))
  // Omission, shortened protection and collateral change must all fail.
  rows[old_slot] = prior[old_slot]
  assert_false(@audit.transfer(prior, rows, target, owner, now, now + 120UL))
  rows[old_slot] = Held(19UL)
  assert_false(@audit.transfer(prior, rows, target, owner, now, now + 120UL))
  rows[old_slot] = Held(20UL)
  for i in 0..<n {
    if i != old_slot && i != target {
      rows[i] = Free
      assert_false(
        @audit.transfer(prior, rows, target, owner, now, now + 120UL),
      )
      break
    }
  }
  trace.restart()
  trace.tick(21UL)
  assert_true(trace.view()[old_slot] is Free)
  trace.engine.stop()
}

///|
test "moving a client covers both sides of a full table and preserves the old promise" {
  for guarded in [true, false] {
    for by_id in [true, false] {
      for i in 0..<8 {
        for j in 0..<8 {
          if i != j {
            check_move(8, i, j, guarded, by_id)
          }
        }
      }
      check_move(4096, 0, 4095, guarded, by_id)
      check_move(4096, 4095, 0, guarded, by_id)
      check_move(4096, 2048, 2047, guarded, by_id)
    }
  }
}
