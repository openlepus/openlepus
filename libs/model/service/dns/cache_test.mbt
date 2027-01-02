///|
fn insert_response(
  f : @dns.Forwarder,
  q : @dns.Query,
  response : Bytes,
  now : Int64,
) -> Bytes raise {
  let a = sending(f.begin(q, false, 0xcafe, now))
  replied(f.receive(a, response[:], now))
}

///|
test "age every TTL from the receipt time and restore the current spelling and ID" {
  let f = forwarder()
  let q = forward_query()
  let variant = forward_query(name=b"\x03Www\x07EXAMPLE\x00", id=4)
  let body = ip_rr() + rr(65000, b"extra", seconds=30)
  let answer = forward_answer(q, answers=1, extra=1, body~)
  assert_eq(
    insert_response(f, q, answer, 123L),
    forward_answer(q, id=q.id, answers=1, extra=1, body~),
  )
  for
    (ms, elapsed) in [(999L, 0), (1000L, 1), (1999L, 1), (4999L, 4), (9999L, 9)] {
    let aged = ip_rr(seconds=10 - elapsed) +
      rr(65000, b"extra", seconds=30 - elapsed)
    let now = 123L + ms
    assert_eq(
      replied(f.begin(variant, false, 0x1234, now)),
      forward_answer(variant, id=4, answers=1, extra=1, body=aged),
    )
  }
  assert_true(f.begin(variant, false, 1, 10123L) is Send(_))
}

///|
test "zero TTL and the TTL high bit prevent reuse, including in additional data" {
  let q = forward_query()
  for seconds in [0, -2147483648, -1] {
    let f = forwarder()
    let body = ip_rr(seconds~)
    let actual = insert_response(f, q, forward_answer(q, answers=1, body~), 0L)
    assert_eq(
      actual,
      forward_answer(q, answers=1, id=q.id, body=ip_rr(seconds=0)),
    )
    assert_true(f.begin(q, false, 1, 0L) is Send(_))
  }
  let f = forwarder()
  let mixed = ip_rr() + rr(65000, b"extra", seconds=0)
  ignore(
    insert_response(f, q, forward_answer(q, answers=1, extra=1, body=mixed), 0L),
  )
  assert_true(f.begin(q, false, 1, 0L) is Send(_))
}

///|
fn soa(seconds : Int32, minimum : Int32, zone~ : Bytes = b"\xc0\x10") -> Bytes {
  let rdata = b"\x02ns\xc0\x10\x04mail\xc0\x10" +
    Bytes::make(16, 0) +
    dnsword(minimum >> 16) +
    dnsword(minimum)
  rr(6, rdata, seconds~, owner=zone)
}

///|
test "only NXDOMAIN spans question types, with the smaller SOA lifetime on both deliveries" {
  let a = forward_query()
  let aaaa = forward_query(kind=28, id=28)
  for (ttl, minimum) in [(5, 30), (30, 5)] {
    for flags in [0x8183, 0x8180] {
      let f = forwarder()
      let reply = forward_answer(a, flags~, authority=1, body=soa(ttl, minimum))
      assert_eq(
        insert_response(f, a, reply, 0L),
        forward_answer(a, id=a.id, flags~, authority=1, body=soa(5, minimum)),
      )
      let query = if flags == 0x8183 { aaaa } else { a }
      if flags == 0x8180 {
        assert_true(f.begin(aaaa, false, 1, 1L) is Send(_))
      }
      assert_eq(
        replied(f.begin(query, false, 2, 4000L)),
        forward_answer(
          query,
          id=query.id,
          flags~,
          authority=1,
          body=soa(1, minimum),
        ),
      )
      assert_true(f.begin(query, false, 3, 5000L) is Send(_))
    }
  }
}

///|
test "skip negative caching without the enclosing SOA, on CNAME and with zero MINIMUM" {
  let q = forward_query()
  for
    packet in [
      forward_answer(q),
      forward_answer(q, flags=0x8183),
      forward_answer(q, flags=0x8183, authority=1, body=soa(30, 0)),
      forward_answer(
        q,
        flags=0x8183,
        authority=1,
        body=soa(10, 10, zone=b"\x03bad\x00"),
      ),
      forward_answer(
        q,
        flags=0x8183,
        answers=1,
        authority=1,
        body=rr(5, b"\x03new\xc0\x10") + soa(5, 30),
      ),
    ] {
    let f = forwarder()
    ignore(insert_response(f, q, packet, 0L))
    assert_true(f.begin(q, false, 1, 0L) is Send(_))
  }
}

///|
test "SERVFAIL, REFUSED and timeouts back off by exact question and expire cleanly" {
  let a = forward_query()
  let aaaa = forward_query(kind=28)
  let f = forwarder()
  ignore(insert_response(f, aaaa, forward_answer(aaaa, flags=0x8185), 0L))
  assert_eq(replied(f.begin(aaaa, false, 3, 100L)), aaaa.error(5))
  ignore(insert_response(f, a, forward_answer(a, flags=0x8182), 100L))
  assert_eq(replied(f.begin(a, false, 4, 1999L)), a.error(2))
  let valid = forward_answer(a, answers=1, body=ip_rr())
  let mut now = 2100L
  for seconds in [4, 8, 16, 30, 30] {
    let attempt = sending(f.begin(a, false, 0xcafe, now))
    assert_eq(replied(f.timeout(attempt, now)), a.error(2))
    assert_true(f.receive(attempt, valid[:], now) is Ignore)
    now += seconds.to_int64() * 1000L
    assert_eq(replied(f.begin(a, false, 1, now - 1L)), a.error(2))
  }
  now += 60000L
  let late = sending(f.begin(a, false, 0xcafe, now))
  assert_eq(replied(f.receive(late, valid[:], now + 500L)), a.error(2))
  assert_false(f.current(late))
  assert_eq(replied(f.begin(a, false, 1, now + 2499L)), a.error(2))
  ignore(insert_response(f, a, valid, now + 2500L))
  assert_eq(
    replied(f.begin(a, false, 1, now + 2501L)),
    forward_answer(a, id=a.id, answers=1, body=ip_rr()),
  )
}

///|
test "upstream FORMERR, timeout and REFUSED back off only the matching EDNS question" {
  let prefix = b"\x00\x00\x29\x04\xd0\x00\x00\x00\x00\x00\x05\xff\x00\x00\x01"
  let query = forward_query(opt=prefix + b"x")
  let retry = forward_query(opt=prefix + b"x", id=7)
  let opt = b"\x00\x00\x29\x04\xd0\x00\x00\x00\x00\x00\x00"
  for code in [1, 2, 5] {
    let f = forwarder(inflight=4)
    if code == 2 {
      let attempt = sending(f.begin(query, false, 1, 0L))
      ignore(f.timeout(attempt, 500L))
    } else {
      let error = forward_answer(query, flags=0x8180 | code, extra=1, body=opt)
      assert_eq(insert_response(f, query, error, 500L), query.error(code))
    }
    assert_eq(replied(f.begin(retry, false, 2, 600L)), retry.error(code))
    assert_eq(replied(f.begin(retry, true, 3, 2499L)), retry.error(code))
    assert_true(
      f.begin(forward_query(opt=prefix + b"y"), false, 4, 2499L) is Send(_),
    )
    assert_true(f.begin(forward_query(), false, 5, 2499L) is Send(_))
    let aaaa = forward_query(kind=28, opt=prefix + b"x")
    assert_true(f.begin(aaaa, false, 6, 2499L) is Send(_))
    let response = forward_answer(retry, answers=1, extra=1, body=ip_rr() + opt)
    assert_eq(
      insert_response(f, retry, response, 2500L),
      forward_answer(retry, id=retry.id, answers=1, extra=1, body=ip_rr() + opt),
    )
  }
}

///|
test "LRU pressure, parallel failure and maximum retained response size" {
  let a = forward_query()
  let b = forward_query(name=b"\x01b\x07example\x00")
  let c = forward_query(name=b"\x01c\x07example\x00")
  let f = forwarder(capacity=2)
  let pending = sending(f.begin(a, false, 1, 0L))
  let answer = forward_answer(a, answers=1, body=ip_rr())
  let first = insert_response(f, a, answer, 1L)
  ignore(f.timeout(pending, 2L))
  ignore(insert_response(f, b, forward_answer(b, answers=1, body=ip_rr()), 3L))
  assert_eq(replied(f.begin(a, false, 1, 4L)), first)
  ignore(insert_response(f, c, forward_answer(c, answers=1, body=ip_rr()), 5L))
  assert_true(f.begin(b, false, 1, 6L) is Send(_))
  assert_eq(replied(f.begin(a, false, 2, 7L)), first)
  let large = forward_query(kind=65000)
  let body = rr(65000, Bytes::make(4096, 0))
  let packet = forward_answer(large, answers=1, body~)
  let over = sending(f.begin(large, true, 0xcafe, 8L))
  assert_eq(
    replied(f.receive(over, packet[:], 9L)),
    forward_answer(large, answers=1, body~, id=large.id),
  )
  assert_true(f.begin(large, true, 1, 10L) is Send(_))
}

///|
test "strip the live OPT from an empty EDNS profile and keep transaction options out of the cache" {
  let wide = b"\x00\x00\x29\x10\x00\x00\x00\x00\x00\x00\x00"
  let bounded = b"\x00\x00\x29\x04\xd0\x00\x00\x00\x00\x00\x00"
  let small = b"\x00\x00\x29\x00\x80\x00\x00\x00\x00\x00\x00"
  let option = b"\x00\x00\x29\x04\xd0\x00\x00\x00\x00\x00\x05\xff\x00\x00\x01x"
  let f = forwarder(inflight=8)
  let q = forward_query(opt=wide)
  let a = sending(f.begin(q, false, 0xcafe, 0L))
  assert_eq(a.payload[q.question_end:].to_owned(), bounded)
  for
    invalid in [
      forward_answer(q, extra=2, body=wide + wide),
      forward_answer(q, answers=1, body=wide),
      forward_answer(q, extra=1, body=wide[:9].to_owned() + b"\x00\x01x"),
    ] {
    assert_true(f.receive(a, invalid[:], 0L) is Ignore)
  }
  let wire = forward_answer(q, answers=1, extra=1, body=ip_rr() + wide)
  let expected = forward_answer(
    q,
    id=q.id,
    answers=1,
    extra=1,
    body=ip_rr() + bounded,
  )
  assert_eq(replied(f.receive(a, wire[:], 0L)), expected)
  assert_eq(replied(f.begin(q, false, 1, 1L)), expected)
  let plain = forward_query()
  assert_true(f.begin(plain, false, 1, 1L) is Send(_))
  assert_true(
    f.begin(forward_query(opt=wide, flags=0x0110), false, 1, 1L) is Send(_),
  )
  let narrow = sending(f.begin(forward_query(opt=small), false, 1, 1L))
  assert_eq(
    narrow.payload[q.question_end + 3:q.question_end + 5].to_owned(),
    b"\x02\x00",
  )
  for original in [forward_query(opt=option), q] {
    let fresh = forwarder()
    let exchange = forward_answer(
      original,
      answers=1,
      extra=1,
      body=ip_rr() + option,
    )
    assert_eq(
      insert_response(fresh, original, exchange, 0L),
      forward_answer(
        original,
        id=original.id,
        answers=1,
        extra=1,
        body=ip_rr() + option,
      ),
    )
    assert_true(fresh.begin(original, false, 1, 1L) is Send(_))
  }
}

///|
test "the longest cacheable TTL has one second left just before expiry" {
  let f = forwarder()
  let q = forward_query()
  let answer = forward_answer(q, answers=1, body=ip_rr(seconds=2147483647))
  ignore(insert_response(f, q, answer, 10L))
  let end = 10L + 2147483647000L
  assert_eq(
    replied(f.begin(q, false, 1, end - 1L)),
    forward_answer(q, id=q.id, answers=1, body=ip_rr(seconds=1)),
  )
  assert_true(f.begin(q, false, 1, end) is Send(_))
}

///|
test "capacity pressure reclaims a newly expired answer before the older live one" {
  let f = forwarder(capacity=2)
  let a = forward_query()
  let b = forward_query(name=b"\x01b\x07example\x00")
  let c = forward_query(name=b"\x01c\x07example\x00")
  ignore(insert_response(f, a, forward_answer(a, answers=1, body=ip_rr()), 0L))
  ignore(
    insert_response(
      f,
      b,
      forward_answer(b, answers=1, body=ip_rr(seconds=1)),
      10L,
    ),
  )
  ignore(
    insert_response(f, c, forward_answer(c, answers=1, body=ip_rr()), 1010L),
  )
  assert_eq(
    replied(f.begin(a, false, 1, 1010L)),
    forward_answer(a, id=a.id, answers=1, body=ip_rr(seconds=9)),
  )
  assert_true(f.begin(b, false, 1, 1010L) is Send(_))
}
