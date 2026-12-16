///|
test "mixed TTLs use the RRset minimum on first delivery, on hits and at expiry" {
  let f = forwarder()
  let opt = b"\x00\x00\x29\x04\xd0\x00\x00\x80\x00\x00\x00"
  let query = forward_query(opt~)
  // A compressed owner and a differently cased spelling share one RRset.
  // Other types, owners and the OPT flags are independent.
  fn packet(
    id : Int32,
    first : Int32,
    second : Int32,
    elapsed : Int32,
  ) -> Bytes {
    let body = ip_rr(seconds=first) +
      rr(1, b"\xc0\x00\x02\x65", seconds=second, owner=b"\x03WwW\xc0\x10") +
      rr(28, Bytes::make(16, 0), seconds=30 - elapsed) +
      rr(1, b"\xc0\x00\x02\x66", seconds=17 - elapsed, owner=b"\x02ns\xc0\x10") +
      opt
    forward_answer(query, id~, answers=2, extra=3, body~)
  }
  let received = packet(0xcafe, 30, 5, 0)
  assert_eq(
    insert_response(f, query, received, 100L),
    packet(query.id, 5, 5, 0),
  )
  assert_eq(replied(f.begin(query, false, 1, 4099L)), packet(query.id, 2, 2, 3))
  assert_true(f.begin(query, false, 1, 5100L) is Send(_))
}

///|
test "zero in one member prevents reuse and leaves a different class unchanged" {
  let query = forward_query()
  let other_class = b"\xc0\x0c\x00\x01\x00\x03\x00\x00\x00\x1e\x00\x04\xc0\x00\x02\x66"
  for extra in [b"", other_class] {
    let f = forwarder()
    let count = if extra.is_empty() { 0 } else { 1 }
    fn packet(id : Int32, seconds : Int32) -> Bytes {
      let body = ip_rr(seconds=0) + rr(1, b"\xc0\x00\x02\x65", seconds~) + extra
      forward_answer(query, id~, answers=2, extra=count, body~)
    }
    assert_eq(
      insert_response(f, query, packet(0xcafe, 30), 0L),
      packet(query.id, 0),
    )
    assert_true(f.begin(query, false, 1, 0L) is Send(_))
  }
}
