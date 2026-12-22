///|
fn forwarder(capacity~ : Int32 = 8, inflight~ : Int32 = 2) -> @dns.Forwarder {
  @dns.Forwarder::new(Some("192.0.2.53"), capacity, inflight, 500L).unwrap()
}

///|
fn dnsword(value : Int32) -> Bytes {
  Bytes::from_array([(value >> 8).to_byte(), value.to_byte()])
}

///|
fn forward_query(
  kind~ : Int32 = 1,
  name~ : Bytes = b"\x03www\x07example\x00",
  id~ : Int32 = 0x1234,
  flags~ : Int32 = 0x0100,
  opt~ : Bytes = b"",
) -> @dns.Query raise {
  let packet = dnsword(id) +
    dnsword(flags) +
    b"\x00\x01\x00\x00\x00\x00" +
    dnsword(if opt.is_empty() { 0 } else { 1 }) +
    name +
    dnsword(kind) +
    b"\x00\x01" +
    opt
  guard @dns.parse(packet[:]) is Ask(query) else { fail("invalid fixture") }
  query
}

///|
fn forward_answer(
  q : @dns.Query,
  id~ : Int32 = 0xcafe,
  flags~ : Int32 = 0x8180,
  answers~ : Int32 = 0,
  authority~ : Int32 = 0,
  extra~ : Int32 = 0,
  body~ : Bytes = b"",
) -> Bytes {
  dnsword(id) +
  dnsword(flags) +
  b"\x00\x01" +
  dnsword(answers) +
  dnsword(authority) +
  dnsword(extra) +
  q.packet[12:q.question_end].to_owned() +
  body
}

///|
fn rr(
  kind : Int32,
  rdata : Bytes,
  owner~ : Bytes = b"\xc0\x0c",
  seconds~ : Int32 = 10,
) -> Bytes {
  owner +
  dnsword(kind) +
  b"\x00\x01" +
  dnsword(seconds >> 16) +
  dnsword(seconds) +
  dnsword(rdata.length()) +
  rdata
}

///|
fn ip_rr(seconds~ : Int32 = 10) -> Bytes {
  rr(1, b"\xc0\x00\x02\x64", seconds~)
}

///|
fn sending(step : @dns.Step) -> @dns.Attempt raise {
  guard step is Send(attempt) else { fail("expected upstream work") }
  attempt
}

///|
fn replied(step : @dns.Step) -> Bytes raise {
  guard step is Reply(packet) else { fail("expected client reply") }
  packet
}

///|
test "a mismatch is ignored without spending a slot, extending a deadline or accepting partial data" {
  let f = forwarder(inflight=1)
  let q = forward_query()
  let a = sending(f.begin(q, false, 0xcafe, 10L))
  assert_eq(a.resolver, "192.0.2.53")
  assert_eq(a.payload[:2].to_owned(), b"\xca\xfe")
  assert_eq(a.payload[2:], q.packet[2:])
  assert_eq(a.deadline_ms, 510L)
  let good = forward_answer(q, answers=1, body=ip_rr())
  for length in 0..<good.length() {
    assert_true(f.receive(a, good[:length], 11L) is Ignore)
  }
  for
    invalid in [
      forward_answer(q, id=0x1234),
      forward_answer(q, flags=0x0100),
      forward_answer(q, flags=0x8980),
      forward_answer(forward_query(name=b"\x03abc\x07example\x00")),
      forward_answer(forward_query(kind=28), flags=0x8380),
      forward_answer(q, answers=65535),
      forward_answer(q, answers=1, body=rr(1, b"bad")),
      forward_answer(q, answers=1, body=rr(28, b"bad")),
      forward_answer(q, answers=1, body=rr(5, b"\xc0\xff")),
      forward_answer(q, answers=1, body=rr(5, b"\xc0\x0c\x00")),
      forward_answer(q, answers=1, body=rr(16, b"\x05tiny")),
      forward_answer(q, authority=1, body=rr(6, b"\xc0\x0c")),
      forward_answer(
        q,
        extra=1,
        body=b"\x00\x00\x29\x04\xd0\x00\x00\x00\x00\x00\x00",
      ),
      good + b"\x00",
    ] {
    assert_true(f.receive(a, invalid[:], 11L) is Ignore)
  }
  for index in [4, 5, q.question_end - 1, q.question_end + 1] {
    let changed = good.to_fixedarray()
    changed[index] = 0xff
    assert_true(f.receive(a, Bytes::from_array(changed[:])[:], 11L) is Ignore)
  }
  assert_true(f.current(a))
  assert_eq(
    replied(f.receive(a, good[:], 509L)),
    forward_answer(q, id=q.id, answers=1, body=ip_rr()),
  )
  assert_false(f.current(a))
  assert_true(f.receive(a, good[:], 509L) is Ignore)
}

///|
test "deliver compressed aliases, arbitrary records and response flags transparently" {
  let f = forwarder()
  let q = forward_query()
  let cname = rr(5, b"\x04host\xc0\x10")
  let address = rr(1, b"\xc0\x00\x02\x01", owner=b"\x04host\xc0\x10")
  let unknown = rr(65000, b"\xc0\xff\x00")
  let body = cname + address + unknown
  let response = forward_answer(q, flags=0x85a0, answers=2, extra=1, body~)
  let a = sending(f.begin(q, false, 0xcafe, 0L))
  assert_eq(
    replied(f.receive(a, response[:], 1L)),
    forward_answer(q, id=q.id, flags=0x85a0, answers=2, extra=1, body~),
  )
}

///|
test "UDP truncation retries once over TCP and still honors the downstream transport" {
  let f = forwarder(inflight=1)
  let q = forward_query(kind=65000)
  let tc = forward_answer(q, flags=0x8380, answers=1, body=b"\xc0")
  let a = sending(f.begin(q, false, 0xcafe, 10L))
  assert_false(a.tcp)
  let retry = sending(f.receive(a, tc[:], 100L))
  assert_true(retry.tcp)
  assert_eq(retry.payload, a.payload)
  assert_eq(retry.deadline_ms, 600L)
  assert_false(f.current(a))
  assert_true(f.current(retry))
  let body = rr(65000, Bytes::make(600, 9))
  let full = forward_answer(q, answers=1, body~)
  assert_true(f.receive(a, full[:], 101L) is Ignore)
  let small = replied(f.receive(retry, full[:], 102L))
  assert_true((small[2] & 2) != 0)
  assert_eq(small.length(), q.question_end)
  assert_eq(
    replied(f.begin(q, true, 123, 103L)),
    forward_answer(q, answers=1, id=q.id, body~),
  )
  f.replace(Some("192.0.2.54"))
  let direct = sending(f.begin(q, true, 0xcafe, 104L))
  assert_true(direct.tcp)
  assert_eq(replied(f.receive(direct, tc[:], 105L)), q.error(2))
  assert_false(f.current(direct))
}

///|
test "reloading the same resolver clears active failure backoff and rejects an old timeout" {
  let f = forwarder()
  let q = forward_query()
  let late = sending(f.begin(q, false, 0xaaaa, 0L))
  let failed = sending(f.begin(q, false, 0xcafe, 1L))
  let servfail = forward_answer(q, flags=0x8182)
  assert_true(f.receive(failed, servfail[:], 2L) is Reply(_))
  assert_eq(replied(f.begin(q, false, 0xcafe, 3L)), q.error(2))
  f.replace(Some(failed.resolver))
  let fresh = sending(f.begin(q, false, 0xcafe, 4L))
  assert_true(fresh.generation > failed.generation)
  assert_true(f.timeout(late, 5L) is Ignore)
  let next = sending(f.begin(q, false, 0xabcd, 6L))
  f.cancel(next)
  let answer = forward_answer(q, answers=1, body=ip_rr())
  assert_true(f.receive(fresh, answer[:], 7L) is Reply(_))
}

///|
test "inflight limits, cancellation and generation identity survive a resolver rollback" {
  for
    (capacity, limit, wait) in [
      (0, 1, 1L),
      (257, 1, 1L),
      (1, 65, 1L),
      (1, 1, 30001L),
    ] {
    assert_true(@dns.Forwarder::new(None, capacity, limit, wait) is None)
  }
  let f = forwarder()
  let q = forward_query()
  let reply = forward_answer(q, answers=1, body=ip_rr())
  let a = sending(f.begin(q, false, 0xcafe, 5L))
  let b = sending(f.begin(q, false, 0xcafe, 5L))
  assert_eq(replied(f.begin(q, false, 4, 6L)), q.error(2))
  f.cancel(a)
  assert_false(f.current(a))
  assert_true(f.current(b))
  assert_true(f.timeout(a, 7L) is Ignore)
  let c = sending(f.begin(q, false, 0xcafe, 7L))
  f.replace(Some("192.0.2.54"))
  assert_false(f.current(c))
  assert_true(f.receive(b, reply[:], 8L) is Ignore)
  let d = sending(f.begin(q, false, 0xcafe, 8L))
  assert_eq(d.resolver, "192.0.2.54")
  assert_true(f.receive(d, reply[:], 9L) is Reply(_))
  assert_true(f.begin(q, false, 0xcafe, 10L) is Reply(_))
  f.replace(Some("192.0.2.53"))
  let e = sending(f.begin(q, false, 0xcafe, 11L))
  assert_true(e.generation > c.generation)
  assert_true(f.receive(c, reply[:], 12L) is Ignore)
  assert_true(f.current(e))
  f.replace(None)
  assert_eq(replied(f.begin(q, false, 0xcafe, 13L)), q.error(2))
  assert_eq(f.stats().capacity_rejections, 1UL)
  f.replace(Some("192.0.2.53"))
  assert_true(f.begin(q, false, 0xcafe, 14L) is Send(_))
}

///|
test "saturated identical attempts cannot escape replacement or advance the new clock" {
  let f = forwarder(inflight=64)
  let q = forward_query()
  let answer = forward_answer(q, answers=1, body=ip_rr())
  let stale = []
  for _ in 0..<64 {
    stale.push(sending(f.begin(q, false, 0xcafe, 0L)))
  }
  assert_eq(replied(f.begin(q, false, 0xcafe, 0L)), q.error(2))
  f.replace(Some("192.0.2.53"))
  let next = sending(f.begin(q, false, 0xcafe, 0L))
  let before = f.stats()
  for prior in stale {
    assert_true(f.receive(prior, answer[:], 500L) is Ignore)
    assert_true(f.timeout(prior, 500L) is Ignore)
    f.cancel(prior)
  }
  assert_eq(f.stats(), before)
  assert_true(f.current(next))
  assert_true(f.receive(next, answer[:], 499L) is Reply(_))
  assert_false(f.current(next))
}

///|
test "exact DNS deadlines and the last representable attempt" {
  let f = forwarder()
  let q = forward_query()
  let answer = forward_answer(q, answers=1, body=ip_rr())
  let last = 0x7fffffffffffffffL - 500L
  let a = sending(f.begin(q, false, 0xcafe, last - 500L))
  assert_eq(replied(f.receive(a, answer[:], last)), q.error(2))
  f.replace(Some("192.0.2.53"))
  assert_eq(replied(f.begin(q, false, 0xcafe, last + 1L)), q.error(2))
  let b = sending(f.begin(q, false, 0xcafe, last))
  assert_eq(b.deadline_ms, 0x7fffffffffffffffL)
  assert_true(f.receive(b, answer[:], last - 1L) is Ignore)
  assert_true(f.current(b))
  assert_true(f.receive(b, answer[:], last) is Reply(_))
  // At MAX there is no headroom for another attempt. Reception ignores
  // the packet and only an explicit timeout retires this flight.
  f.replace(Some("192.0.2.53"))
  let c = sending(f.begin(q, false, 0xcafe, last))
  let end = c.deadline_ms
  assert_eq(end, 0x7fffffffffffffffL)
  assert_true(f.receive(c, answer[:], end) is Ignore)
  assert_true(f.current(c))
  assert_eq(replied(f.timeout(c, end)), q.error(2))
  assert_false(f.current(c))
}

///|
test "a full upstream pool rejects only misses and preserves the last result" {
  let f = forwarder(inflight=1)
  let warm = forward_query()
  let answer = forward_answer(warm, answers=1, body=ip_rr())
  let cached = insert_response(f, warm, answer, 0L)
  let miss = forward_query(kind=28)
  let active = sending(f.begin(miss, false, 1, 10L))
  assert_eq(replied(f.begin(miss, true, 2, 11L)), miss.error(2))
  assert_eq(replied(f.begin(warm, false, 0, 12L)), cached)
  let after = f.stats()
  assert_eq(after.queries, 4UL)
  assert_eq(after.cache_hits, 1UL)
  assert_eq(after.capacity_rejections, 1UL)
  assert_eq(after.servfail, 0UL)
  assert_eq(after.last_ms, Some(0L))
  assert_eq(after.last_result, Some(Answer))
  f.cancel(active)
  assert_true(f.begin(miss, false, 0, 13L) is Send(_))
}

///|
test "wait budgets belong to a single attempt and cannot grow on clock rollback" {
  let f = forwarder()
  let q = forward_query()
  let a = sending(f.begin(q, false, 42, 10L))
  let b = sending(f.begin(q, false, 42, 11L))
  assert_eq(f.remaining_ms(a, 10L), Some(0L))
  assert_eq(f.remaining_ms(a, 509L), Some(1L))
  assert_eq(f.remaining_ms(a, 510L), Some(0L))
  assert_eq(f.remaining_ms(b, 510L), Some(1L))
  f.cancel(a)
  assert_eq(f.remaining_ms(a, 510L), None)
  assert_eq(f.remaining_ms(b, 510L), Some(1L))
  f.replace(Some("192.0.2.53"))
  assert_eq(f.remaining_ms(b, 510L), None)
  assert_true(f.timeout(b, 511L) is Ignore)
}
