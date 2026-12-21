///|
fn dual() -> @dns.Forwarder {
  @dns.Forwarder::new(Some("192.0.2.53"), 8, 1, 500L, alternate="192.0.2.54").unwrap()
}

///|
test "only a completed resolution can refresh upstream status or enter the cache" {
  let f = dual()
  let q = forward_query()
  let first = sending(f.begin(q, false, 0xcafe, 0L))
  let alternate = sending(f.timeout(first, 500L))
  assert_eq(alternate.resolver, "192.0.2.54")
  assert_false(alternate.tcp)
  assert_eq(alternate.deadline_ms, 1000L)
  assert_eq(f.stats().timeouts, 1UL)
  assert_eq(f.stats().last_result, None)
  assert_eq(replied(f.begin(q, true, 0, 501L)), q.error(2))
  assert_eq(f.stats().capacity_rejections, 1UL)
  assert_eq(f.stats().last_ms, None)
  let answer = forward_answer(q, answers=1, body=ip_rr())
  assert_true(f.receive(first, answer[:], 501L) is Ignore)
  let expected = forward_answer(q, id=q.id, answers=1, body=ip_rr())
  assert_eq(replied(f.receive(alternate, answer[:], 502L)), expected)
  let observed = f.stats()
  assert_eq(observed.queries, 2UL)
  assert_eq(observed.cache_hits, 0UL)
  assert_eq(observed.forwarded, 1UL)
  assert_eq(observed.alternate_attempts, 1UL)
  assert_eq(observed.alternate_successes, 1UL)
  assert_eq(observed.last_result, Some(Answer))
  assert_eq(observed.last_ms, Some(502L))
  assert_eq(replied(f.begin(q, true, 0, 700L)), expected)
  f.local_question(hit=true)
  f.local_question(hit=false)
  assert_eq(f.stats().queries, 5UL)
  assert_eq(f.stats().cache_hits, 1UL)
  assert_eq(f.stats().local_hits, 1UL)
  assert_eq(f.stats().last_ms, observed.last_ms)
  assert_eq(observed.queries, 2UL)
}

///|
test "a positive or negative answer from the primary does not query a second server" {
  for flags in [0x8180, 0x8183] {
    let f = dual()
    let q = forward_query()
    let response = forward_answer(q, flags~, authority=1, body=soa(5, 5))
    let expected = insert_response(f, q, response, 10L)
    assert_eq(replied(f.begin(q, false, 0, 11L)), expected)
    assert_eq(f.stats().alternate_attempts, 0UL)
    assert_eq(f.stats().cache_hits, 1UL)
    assert_eq(f.stats().last_result, Some(Answer))
    assert_eq(f.stats().last_ms, Some(10L))
  }
}

///|
test "failure suppression follows exhaustion, never a failed primary or replay" {
  for flags in [0x8181, 0x8182, 0x8185] {
    let f = dual()
    let q = forward_query()
    let first = sending(f.begin(q, true, 0xcafe, 0L))
    let error = forward_answer(q, flags~)
    let retry = sending(f.receive(first, error[:], 20L))
    assert_true(retry.tcp)
    assert_eq(retry.resolver, "192.0.2.54")
    assert_eq(f.stats().last_result, None)
    let result = replied(f.receive(retry, error[:], 30L))
    assert_eq(result, forward_answer(q, id=q.id, flags~))
    assert_eq(replied(f.begin(q, false, 0, 2029L)), q.error(flags & 15))
    let stats = f.stats()
    assert_eq(stats.queries, 2UL)
    assert_eq(stats.last_ms, Some(30L))
    assert_eq(stats.cache_hits, 0UL)
    assert_eq(stats.forwarded, 0UL)
    assert_eq(stats.alternate_successes, 0UL)
    match flags {
      0x8182 => {
        assert_eq(stats.servfail, 2UL)
        assert_eq(stats.last_result, Some(Servfail))
      }
      0x8185 => {
        assert_eq(stats.refused, 2UL)
        assert_eq(stats.last_result, Some(Refused))
      }
      _ => {
        assert_eq(stats.other_failures, 2UL)
        assert_eq(stats.last_result, Some(OtherFailure))
      }
    }
    let fresh = sending(f.begin(q, false, 0xcafe, 2030L))
    assert_eq(fresh.resolver, first.resolver)
    let answer = forward_answer(q, answers=1, body=ip_rr())
    assert_true(f.receive(fresh, answer[:], 2031L) is Reply(_))
    assert_eq(f.stats().last_result, Some(Answer))
  }
}

///|
test "each endpoint can retry TCP once and cannot return to the first" {
  let f = dual()
  let q = forward_query()
  let tc = forward_answer(q, flags=0x8380)
  let a = sending(f.begin(q, false, 0xcafe, 0L))
  let b = sending(f.receive(a, tc[:], 10L))
  assert_true(b.tcp)
  let c = sending(f.unavailable(b, 15L))
  assert_false(c.tcp)
  assert_eq(c.resolver, "192.0.2.54")
  let d = sending(f.receive(c, tc[:], 25L))
  assert_true(d.tcp)
  assert_eq(d.resolver, c.resolver)
  assert_eq(replied(f.timeout(d, 525L)), q.error(2))
  let stats = f.stats()
  assert_eq(stats.queries, 1UL)
  assert_eq(stats.other_failures, 1UL)
  assert_eq(stats.timeouts, 1UL)
  assert_eq(stats.servfail, 0UL)
  assert_eq(stats.alternate_attempts, 1UL)
  assert_eq(stats.last_result, Some(Timeout))
  assert_eq(replied(f.begin(q, false, 0, 2524L)), q.error(2))
  assert_eq(f.stats().last_ms, Some(525L))
}

///|
test "changing only the alternate, revocation and rollback fence old attempts and observations" {
  assert_true(@dns.Forwarder::new(None, 1, 1, 10L, alternate="a") is None)
  assert_true(@dns.Forwarder::new(Some("a"), 1, 1, 10L, alternate="a") is None)
  let f = dual()
  let q = forward_query()
  let a = sending(f.begin(q, false, 0xcafe, 0L))
  let stale = sending(f.timeout(a, 500L))
  f.replace(Some(a.resolver), alternate="192.0.2.55")
  assert_eq(f.stats().generation, 2UL)
  assert_eq(f.stats().last_ms, None)
  let current = sending(f.begin(q, false, 0xcafe, 501L))
  let second = sending(f.unavailable(current, 502L))
  assert_eq(second.resolver, "192.0.2.55")
  let answer = forward_answer(q, answers=1, body=ip_rr())
  assert_true(f.receive(second, answer[:], 503L) is Reply(_))
  f.replace(None, alternate="192.0.2.55")
  assert_false(f.stats().has_resolver)
  assert_eq(f.stats().last_result, None)
  assert_eq(replied(f.begin(q, false, 0xcafe, 504L)), q.error(2))
  assert_eq(f.stats().servfail, 0UL)
  f.replace(Some(a.resolver), alternate=stale.resolver)
  assert_eq(f.stats().generation, 4UL)
  let fresh = sending(f.begin(q, false, 0xcafe, 505L))
  let before = f.stats()
  assert_true(f.receive(stale, answer[:], 506L) is Ignore)
  assert_true(f.timeout(stale, 507L) is Ignore)
  assert_true(f.unavailable(stale, 508L) is Ignore)
  assert_eq(f.stats(), before)
  assert_true(f.current(fresh))
  assert_true(f.receive(fresh, answer[:], 509L) is Reply(_))
  assert_true(f.stats().has_resolver)
  assert_eq(f.stats().last_ms, Some(509L))
}
