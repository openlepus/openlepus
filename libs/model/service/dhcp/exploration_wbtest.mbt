///|
/// Keep old handles across subsequent packets, ticks and replacements.
/// Check the real table after each step with exact, interned client keys.
test "mixed events preserve client ownership and deadline bounds" {
  let pool : Pool = {
    network: {
      server_id: 0xc0000201U,
      mask: 0xffffff00U,
      router: 0xc0000201U,
      dns: 0xc0000235U,
    },
    first: first_ip,
    last: first_ip + 3U,
    lease_seconds: 120U,
  }
  let macs = [b"\x02abcda", b"\x02abcdb", b"\x02abcdc", b"\x02abcdd"]
  let server = Some(pool.network.server_id)
  for limit in [1, 2, 3, 4] {
    for guard_second in [true, false] {
      let mut seed = 0x6b90e2a8U + limit.reinterpret_as_uint()
      let trace : Trace = {
        owners: Map([]),
        engine: Engine::start(
          Store::new(Lan, limit, guard_second~).unwrap(),
          pool,
          0UL,
        ).unwrap(),
      }
      let checks : Array[AddressCheck] = []
      let mut now = 0UL
      for _ in 0..<2048 {
        seed = seed * 1664525U + 1013904223U
        let who = (seed >> 28).reinterpret_as_int() % 4
        let addr = first_ip + (seed >> 16) % 4U
        let req : Request = {
          kind: Discover,
          xid: (seed >> 24) % 4U,
          chaddr: macs[who],
          broadcast: false,
          ciaddr: 0U,
          server_id: None,
          requested: Some(addr),
          hostname: None,
          parameters: None,
          client_id: if (seed & 0x8000U) == 0U {
            None
          } else {
            Some(b"\x00id")
          },
          lease_seconds: if (seed & 64U) == 0U {
            None
          } else {
            Some(8U)
          },
        }
        let engine = trace.engine
        let key = trace.id(req.client())
        let op = ((seed >> 8) % 24U).reinterpret_as_int()
        let act = match op {
          0..<=4 => trace.packet(req, Discover(key))
          5..<=7 => trace.packet(req, Discover(key), direct=true)
          8..<=11 =>
            if checks.is_empty() {
              Done(None)
            } else {
              let check = checks[(seed >> 22).reinterpret_as_int() %
                checks.length()]
              trace.finish(
                check,
                if op == 8 {
                  Occupied
                } else if op == 9 {
                  Inconclusive
                } else {
                  Silent
                },
              )
            }
          12..<=15 =>
            trace.packet(
              { ..req, kind: Request, server_id: server, },
              Grant(key),
            )
          16 =>
            trace.packet(
              { ..req, kind: Request, server_id: Some(0xc0000202U), },
              Withdraw(key),
            )
          17 =>
            trace.packet(
              {
                ..req,
                kind: Release,
                requested: None,
                ciaddr: addr,
                server_id: server,
              },
              Release(key),
            )
          18 =>
            trace.packet(
              { ..req, kind: Decline, server_id: server, },
              Decline(key),
            )
          19 =>
            trace.packet(
              { ..req, kind: Request, requested: None, ciaddr: addr, },
              Grant(key),
            )
          20 => {
            let next = if (seed & 0x800U) == 0U {
              pool
            } else {
              { ..pool, first: first_ip + 2U, }
            }
            let reservations = if who == 0 {
              [{ chaddr: macs[0], address: next.last, }]
            } else {
              []
            }
            let before = trace.view()
            trace.engine = engine.replace(next, now, reservations~).unwrap()
            trace.verify(before, Retire)
            Done(None)
          }
          _ => {
            now += [1UL, 2UL, 60UL, 600UL][who]
            trace.tick(now)
            Done(None)
          }
        }
        match act {
          Check(c) => {
            checks.push(c)
            if checks.length() > 6 {
              ignore(checks.remove(0))
            }
            assert_true(c.current())
            assert_true(c.remaining is (0..<=3))
          }
          Done(Some(reply)) => {
            guard reply.at(now) is Some(packet) else {
              fail("lost immediate reply")
            }
            if packet.lease_seconds is Some(seconds) {
              assert_true(seconds > 0U && seconds <= pool.lease_seconds)
            }
          }
          Done(None) => ()
        }
        let store = trace.engine.store
        for row in store.slots() {
          match row.state {
            Checking(p, _) =>
              assert_true(now < p.expires_at && p.expires_at <= now + 2UL)
            Pending(p) =>
              assert_true(now < p.expires_at && p.expires_at <= now + 60UL)
            Assigned(l, r, p) => {
              assert_true(store.occupied(l.expires_at, now))
              if r is Some(receipt) {
                assert_true(receipt.at <= now && receipt.at < l.expires_at)
              }
              if p is Some(offer) {
                assert_true(
                  now < offer.expires_at && offer.expires_at <= now + 60UL,
                )
              }
            }
            Quarantined(d) =>
              assert_true(store.occupied(d, now) && d <= now + 600UL)
            Held(d) => assert_true(store.occupied(d, now) && d <= now + 120UL)
          }
        }
      }
    }
  }
}
