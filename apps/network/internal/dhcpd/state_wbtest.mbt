///|
fn test_pool() -> @dhcp.Pool raise {
  let (dev, pool) = config([
    "lepus-dhcp", "--pid-file=/run/dhcp.pid", "eth1", "10.42.0.1", "255.255.255.0",
    "10.42.0.100", "10.42.0.103",
  ])
  assert_eq(dev, "eth1")
  assert_eq(pool.network.dns, pool.network.server_id)
  assert_eq(pool.network.router, pool.network.server_id)
  pool
}

///|
async test "worker replacement retains opaque identities and quarantines on this boot only" {
  let root = @fs.tmpdir(prefix="worker-replace")
  defer @fs.remove(root, recursive=true)
  let path = root + "/leases"
  let pool = test_pool()
  let store = recover(read_state(path), 10UL)
  let engine = @dhcp.Engine::start(store, pool, 10UL).unwrap()
  let id = b"\xff\x01\x00\x02"
  let peer : @dhcp.Request = {
    kind: Discover,
    chaddr: b"\x02\x00\x00\x00\x00\xab",
    client_id: Some(id),
    xid: 22U,
    ciaddr: 0U,
    broadcast: false,
    server_id: None,
    requested: None,
    hostname: Some(b"peer\n\xff"),
    lease_seconds: Some(30U),
    parameters: None,
  }
  let offer = engine.receive(10UL, peer).unwrap()
  let select = {
    ..peer,
    kind: Request,
    server_id: Some(pool.network.server_id),
    requested: Some(offer.yiaddr),
  }
  assert_eq(engine.receive(10UL, select).unwrap().kind, Ack)
  let other = { ..peer, client_id: None, xid: 23U, }
  let second = engine.receive(11UL, other).unwrap()
  ignore(
    engine.receive(11UL, {
      ..other,
      kind: Decline,
      server_id: select.server_id,
      lease_seconds: None,
      requested: Some(second.yiaddr),
    }),
  )
  let current = engine.snapshot().unwrap()
  assert_eq(current.counts.bound, 1)
  assert_eq(current.counts.declined, 1)
  let body = table(current, 11UL, 100UL)
  assert_true(body.has_prefix("129 02:00:00:00:00:ab 10.42.0.100 * ff010002 "))
  replace(path, body)
  // A partial staging file can never become the next owner's input.
  @fs.write_text(path + ".tmp", "incomplete")
  engine.stop()
  let replacement = @dhcp.Engine::start(
    recover(read_state(path), 12UL),
    pool,
    12UL,
  ).unwrap()
  let next = replacement.snapshot().unwrap()
  assert_eq(next.leases, current.leases)
  assert_eq(next.conflicts, current.conflicts)
  assert_eq(next.counts.available, 2)
  ignore(replacement.tick(40UL))
  assert_eq(replacement.snapshot().unwrap().counts.bound, 1)
  assert_true(replacement.tick(41UL))
  replace(path, table(replacement.snapshot().unwrap(), 41UL, 0UL))
  assert_eq(read_state(path), "#declined 10.42.0.101 611\n")
  ignore(replacement.tick(611UL))
  assert_eq(replacement.snapshot().unwrap().counts.declined, 1)
  assert_true(replacement.tick(612UL))
  replace(path, table(replacement.snapshot().unwrap(), 612UL, 0UL))
  assert_eq(read_state(path), "")
}

///|
test "invalid ports and damaged or contradictory bindings fail before serving" {
  for input in ["", "0", "10.42.0.256", "10.42.00.1", "10.42.0.1 "] {
    assert_true(
      try {
        ignore(ipv4(input))
        false
      } catch {
        _ => true
      },
    )
  }
  let row = "1000 02:00:00:00:00:ab 10.42.0.100 peer 0102 70656572 610\n"
  for
    input in [
      "incomplete",
      row + row,
      row + "#declined 10.42.0.100 110\n",
      "#declined 10.42.0.200 broken\n",
      "1000 0200000000ab 10.42.0.101 * * * 42\n",
    ] {
    assert_true(
      try {
        ignore(recover(input, 10UL))
        false
      } catch {
        _ => true
      },
    )
  }
  assert_true(
    try {
      ignore(config(["worker", "eth2"]))
      false
    } catch {
      _ => true
    },
  )
}
