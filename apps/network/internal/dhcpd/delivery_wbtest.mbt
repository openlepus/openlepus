///|
fn discover() -> @dhcp.Request {
  {
    kind: Discover,
    xid: 42U,
    broadcast: true,
    ciaddr: 0U,
    chaddr: b"\x02\x00\x00\x00\x00\xab",
    client_id: None,
    requested: None,
    server_id: None,
    lease_seconds: Some(8U),
    parameters: Some(b"\x3a\x3b"),
    hostname: None,
  }
}

///|
fn select(pool : @dhcp.Pool) -> @dhcp.Request {
  {
    ..discover(),
    kind: Request,
    requested: Some(pool.first),
    server_id: Some(pool.network.server_id),
  }
}

///|
/// Capture the datagram at the final syscall boundary. Literal DHCP
/// option bytes below include the message type, server and END.
fn check_delivery(
  pending : @dhcp.PendingReply,
  request : @dhcp.Request,
  samples : Array[UInt64],
  options~ : Bytes = b"",
  expect~ : Delivery = Sent,
  on_sample~ : (Int32) -> Unit = _ => (),
  cancelled~ : () -> Bool = () => false,
) -> Unit raise {
  let packets = []
  let mut reads = 0
  let result = reply_once(
    pending,
    1U,
    () => {
      reads += 1
      on_sample(reads)
      samples[reads - 1]
    },
    cancelled,
    (_, data) => {
      packets.push(data)
      !(expect is SendFailed)
    },
  )
  assert_true(
    match (result, expect) {
      (Sent, Sent) | (Suppressed, Suppressed) | (SendFailed, SendFailed) => true
      _ => false
    },
  )
  assert_eq(reads, samples.length())
  assert_eq(packets.length(), if expect is Suppressed { 0 } else { 1 })
  if result is Sent {
    assert_eq(packets[0][28 + 28:28 + 34], request.chaddr[:])
    assert_true(packets[0][28 + 240:].has_prefix(options[:]))
  }
}

///|
test "OFFER, INFORM ACK and NAK survive an encoding boundary without a new grant" {
  let pool = test_pool()
  let server = @dhcp.Engine::start(
    @dhcp.Store::new(Lan, 4).unwrap(),
    pool,
    10UL,
  ).unwrap()
  let first = discover()
  let offer = server.prepare(10UL, first).unwrap()
  check_delivery(
    offer,
    first,
    [10UL, 11UL],
    options=b"\x35\x01\x02\x36\x04\x0a\x2a\x00\x01\x33\x04\x00\x00\x00\x08\x3a\x04\x00\x00\x00\x04\x3b\x04\x00\x00\x00\x07\xff",
  )
  let inform = {
    ..first,
    kind: Inform,
    ciaddr: pool.last,
    lease_seconds: None,
  }
  check_delivery(
    server.prepare(11UL, inform).unwrap(),
    inform,
    [11UL, 12UL],
    options=b"\x35\x01\x05\x36\x04\x0a\x2a\x00\x01\xff",
  )
  let wrong = { ..select(pool), requested: Some(0xc0000201U), }
  check_delivery(
    server.prepare(12UL, wrong).unwrap(),
    wrong,
    [12UL, 13UL],
    options=b"\x35\x01\x06\x36\x04\x0a\x2a\x00\x01\xff",
  )
  assert_eq(server.snapshot().unwrap().counts.bound, 0)
}

///|
async test "a disk delay and a second boundary consume the same committed ACK lifetime" {
  let root = @fs.tmpdir(prefix="dhcp-delay")
  defer @fs.remove(root, recursive=true)
  let pool = test_pool()
  let disk = test_volume(root)
  let server = restart(disk, pool, 20UL)
  let empty = server.snapshot().unwrap()
  ignore(server.receive(20UL, discover()).unwrap())
  let request = select(pool)
  let pending = server.prepare(20UL, request).unwrap()
  let bound = server.snapshot().unwrap()
  assert_true(disk.checkpoint(root, empty, bound, 20UL))
  check_delivery(
    pending,
    request,
    [20UL, 21UL, 21UL],
    options=b"\x35\x01\x05\x36\x04\x0a\x2a\x00\x01\x33\x04\x00\x00\x00\x07\x3a\x04\x00\x00\x00\x03\x3b\x04\x00\x00\x00\x06\xff",
  )
  assert_eq(server.snapshot().unwrap(), bound)
  let renewal = { ..discover(), kind: Request, xid: 43U, ciaddr: pool.first, }
  let fresh = server.prepare(24UL, renewal).unwrap()
  let renewed = server.snapshot().unwrap()
  assert_true(disk.checkpoint(root, bound, renewed, 24UL))
  check_delivery(
    fresh,
    renewal,
    [27UL, 28UL, 28UL],
    options=b"\x35\x01\x05\x36\x04\x0a\x2a\x00\x01\x33\x04\x00\x00\x00\x04\x3a\x04\x00\x00\x00\x02\x3b\x04\x00\x00\x00\x03\xff",
  )
  assert_eq(server.snapshot().unwrap(), renewed)
  server.stop()
  let restored = restart(disk, pool, 28UL)
  assert_eq(restored.snapshot().unwrap().leases[0].expires_at, 32UL)
  // A fixed-term offer also shrinks. Below four seconds the encoder
  // omits both timers rather than emitting invalid T1 or T2.
  let again = { ..discover(), xid: 44U, lease_seconds: None, }
  check_delivery(
    restored.prepare(28UL, again).unwrap(),
    again,
    [28UL, 29UL, 29UL],
    options=b"\x35\x01\x02\x36\x04\x0a\x2a\x00\x01\x33\x04\x00\x00\x00\x03\xff",
  )
}

///|
test "expiry, reversal, a second rollover and lost ownership suppress stale data" {
  let pool = test_pool()
  let req = select(pool)
  let start = () => {
    @dhcp.Engine::start(@dhcp.Store::new(Lan, 4).unwrap(), pool, 20UL).unwrap()
  }
  for
    samples in [
      [19UL],
      [28UL],
      [27UL, 28UL],
      [25UL, 24UL],
      [20UL, 21UL, 20UL],
      [20UL, 21UL, 22UL],
    ] {
    let server = start()
    ignore(server.receive(20UL, discover()))
    check_delivery(
      server.prepare(20UL, req).unwrap(),
      req,
      samples,
      expect=Suppressed,
    )
  }
  let server = start()
  let offer = discover()
  check_delivery(
    server.prepare(20UL, offer).unwrap(),
    offer,
    [79UL, 80UL],
    expect=Suppressed,
  )
  let next = start()
  ignore(next.receive(20UL, offer))
  let pending = next.prepare(20UL, req).unwrap()
  check_delivery(pending, req, [20UL, 21UL, 21UL], expect=Suppressed, on_sample=i => {
    if i == 3 {
      ignore(next.replace(pool, 21UL).unwrap())
    }
  })
}

///|
test "final ACKs omit unrepresentable timers and never advertise the guard second" {
  let pool = test_pool()
  let store = @dhcp.Store::new(Lan, 4, guard_second=true).unwrap()
  let server = @dhcp.Engine::start(store, pool, 20UL).unwrap()
  ignore(server.receive(20UL, discover()))
  let request = select(pool)
  check_delivery(
    server.prepare(20UL, request).unwrap(),
    request,
    [20UL, 20UL],
    options=b"\x35\x01\x05\x36\x04\x0a\x2a\x00\x01\x33\x04\x00\x00\x00\x08\x3a\x04\x00\x00\x00\x04\x3b\x04\x00\x00\x00\x07\xff",
  )
  check_delivery(
    server.prepare(24UL, request).unwrap(),
    request,
    [24UL, 25UL, 25UL],
    options=b"\x35\x01\x05\x36\x04\x0a\x2a\x00\x01\x33\x04\x00\x00\x00\x03\xff",
  )
  check_delivery(
    server.prepare(26UL, request).unwrap(),
    request,
    [26UL, 27UL, 27UL],
    options=b"\x35\x01\x05\x36\x04\x0a\x2a\x00\x01\x33\x04\x00\x00\x00\x01\xff",
  )
  check_delivery(
    server.prepare(27UL, request).unwrap(),
    request,
    [27UL, 28UL],
    expect=Suppressed,
  )
  assert_false(server.tick(28UL))
  assert_eq(server.snapshot().unwrap().counts.bound, 1)
  assert_true(server.tick(29UL))
}

///|
test "cancellation blocks the send and a failed transport is never retried" {
  let pool = test_pool()
  let server = @dhcp.Engine::start(
    @dhcp.Store::new(Lan, 4).unwrap(),
    pool,
    20UL,
  ).unwrap()
  let req = discover()
  let mut cancelled = false
  check_delivery(
    server.prepare(20UL, req).unwrap(),
    req,
    [20UL, 20UL],
    expect=Suppressed,
    on_sample=i => if i == 2 { cancelled = true },
    cancelled=() => cancelled,
  )
  check_delivery(
    server.prepare(20UL, req).unwrap(),
    req,
    [],
    expect=Suppressed,
    cancelled=() => true,
  )
  let ack = select(pool)
  check_delivery(
    server.prepare(20UL, ack).unwrap(),
    ack,
    [20UL, 21UL, 21UL],
    expect=SendFailed,
  )
}

///|
test "idle reports distinguish no input, receive error, storage and delivery" {
  let trace = observation()
  assert_eq(
    trace.sample(),
    Some(
      "dhcp counts received=0 recv_error=0 unavailable=0 suppressed=0 send_failed=0 sent=0\n",
    ),
  )
  assert_eq(trace.sample(), None)
  trace.received = 3
  for result in [Sent, Suppressed, SendFailed] {
    trace.record(result)
  }
  assert_eq(
    trace.sample(),
    Some(
      "dhcp counts received=3 recv_error=0 unavailable=0 suppressed=1 send_failed=1 sent=1\n",
    ),
  )
  for i in 4..<10 {
    trace.received = i
    assert_true(trace.sample() is Some(_))
  }
  trace.received = 10
  assert_eq(trace.sample(), None)
  assert_true(
    trace.sample(recv_error=1).unwrap().contains("recv_error=1 unavailable=0"),
  )
  assert_true(
    observation()
    .sample(unavailable=1)
    .unwrap()
    .contains("recv_error=0 unavailable=1"),
  )
}
