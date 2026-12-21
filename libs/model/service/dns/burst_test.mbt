///|
/// Exercise the wired worker's 32 slots with distinct outstanding names.
/// No adapter clock or packet scheduling is involved.
test "wired DNS preserves local and warm answers across the 32-flight boundary" {
  let records = [@dns.Record::new("rescue.test", A(0x0a00020fU)).unwrap()]
  let lan_query = local_packet(recovery_name, 1)
  for demand in [1, 32, 40] {
    let f = @dns.Forwarder::new(Some("192.0.2.53"), 128, 32, 1000L).unwrap()
    let warm = forward_query()
    let seed = sending(f.begin(warm, false, 0xcafe, 0L))
    let answer = forward_answer(warm, answers=1, body=ip_rr())
    let cached = replied(f.receive(seed, answer[:], 1L))
    let accepted : Array[(@dns.Attempt, @dns.Query)] = []
    for i in 0..<demand {
      let name = b"\x02" +
        Bytes::from_array([(97 + i / 10).to_byte(), (48 + i % 10).to_byte()]) +
        b"\x07example\x00"
      let q = forward_query(name~, id=i)
      let step = f.begin(q, false, 0xcafe, 2L)
      if i < 32 {
        accepted.push((sending(step), q))
      } else {
        assert_eq(replied(step), q.error(2))
      }
    }
    guard f.dispatch(
        @dns.parse(lan_query),
        records[:],
        tcp=false,
        recursive=true,
      )
      is Ready(pending) else {
      fail("local lookup blocked by outstanding misses")
    }
    let lan_answer = pending.for_write(records[:]).unwrap()
    assert_eq(
      lan_answer[lan_answer.length() - 4:].to_owned(),
      b"\x0a\x00\x02\x0f",
    )
    assert_eq(replied(f.begin(warm, false, 0xcafe, 3L)), cached)
    assert_eq(f.stats().cache_hits, 1UL)
    assert_eq(f.stats().local_hits, 1UL)
    assert_eq(f.stats().servfail, 0UL)
    assert_eq(f.stats().timeouts, 0UL)
    for (attempt, q) in accepted {
      let reply = forward_answer(q, answers=1, body=ip_rr())
      assert_eq(
        replied(f.receive(attempt, reply[:], 4L)),
        forward_answer(q, id=q.id, answers=1, body=ip_rr()),
      )
    }
    let retry = forward_query(name=b"\x02d2\x07example\x00")
    let next = sending(f.begin(retry, false, 0xcafe, 5L))
    f.cancel(next)
    assert_false(f.current(next))
  }
}
