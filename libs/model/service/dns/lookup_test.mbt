///|
test "lookup builds a canonical recursive question" {
  let lookup = @dns.Lookup::new("Example.COM.", 0x1234).unwrap()
  assert_eq(
    lookup.packet(),
    b"\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x07example\x03com\x00\x00\x01\x00\x01",
  )
  assert_true(@dns.Lookup::new("bad..name", 1) is None)
  assert_true(@dns.Lookup::new("bad name", 1) is None)
  let ipv6 = @dns.Lookup::new("example.com", 1, ipv6=true).unwrap().packet()
  assert_eq(ipv6[ipv6.length() - 4:], b"\x00\x1c\x00\x01"[:])
}

///|
test "lookup validates transaction and returns typed answers" {
  let lookup = @dns.Lookup::new("example.com", 0x1234).unwrap()
  let question = lookup.packet()[12:].to_owned()
  let response = b"\x12\x34\x81\x80\x00\x01\x00\x01\x00\x00\x00\x00" +
    question +
    b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x3c\x00\x04\xc0\x00\x02\x01"
  guard lookup.receive(response[:]) is Some(Complete(rcode=0, answers~)) else {
    fail("expected validated answer")
  }
  assert_eq(answers.length(), 1)
  assert_true(answers[0].value is Address4(b"\xc0\x00\x02\x01"))
  assert_eq(answers[0].owner, b"\x07example\x03com\x00")
  assert_true(
    lookup.receive((b"\x12\x35" + response[2:].to_owned())[:]) is None,
  )
  assert_true(lookup.receive(response[:response.length() - 1]) is None)
  let truncated = b"\x12\x34\x83\x80\x00\x01\x00\x00\x00\x00\x00\x00" + question
  assert_true(lookup.receive(truncated[:]) is Some(Truncated))
}

///|
test "lookup preserves negative and alias responses without inventing answers" {
  let lookup = @dns.Lookup::new("example.com", 7).unwrap()
  let question = lookup.packet()[12:].to_owned()
  let negative = b"\x00\x07\x81\x83\x00\x01\x00\x00\x00\x00\x00\x00" + question
  guard lookup.receive(negative[:]) is Some(Complete(rcode=3, answers~)) else {
    fail("expected name error")
  }
  assert_true(answers.is_empty())
  let alias_packet = b"\x00\x07\x81\x80\x00\x01\x00\x01\x00\x00\x00\x00" +
    question +
    b"\xc0\x0c\x00\x05\x00\x01\x00\x00\x00\x3c\x00\x08\x05alias\xc0\x14"
  guard lookup.receive(alias_packet[:]) is Some(Complete(rcode=0, answers~)) &&
    answers is [{ value: Alias(name), .. }] else {
    fail("expected alias")
  }
  assert_eq(name, b"\x05alias\x03com\x00")
  let bad_alias = alias_packet[:alias_packet.length() - 1].to_owned() + b"\xff"
  assert_true(lookup.receive(bad_alias[:]) is None)
}
