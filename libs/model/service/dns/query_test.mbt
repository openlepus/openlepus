///|
/// Case and the transaction ID are deliberately distinct from cached data.
fn local_packet(
  name : Bytes,
  qtype : Int32,
  extra~ : Bytes = b"",
  flags~ : Bytes = b"\x01\x00",
  qclass~ : Byte = 1,
) -> Bytes {
  b"\x12\x34" +
  flags +
  b"\x00\x01\x00\x00\x00\x00\x00" +
  (if extra.is_empty() { b"\x00" } else { b"\x01" }) +
  name +
  Bytes::from_array([(qtype >> 8).to_byte(), qtype.to_byte(), 0, qclass]) +
  extra
}

///|
fn local_ask(data : Bytes) -> @dns.Query raise {
  guard @dns.parse(data[:]) is Ask(query) else { fail("expected a question") }
  query
}

///|
fn direct_reply(data : Bytes) -> Bytes raise {
  guard @dns.parse(data[:]) is Respond(reply) else { fail("expected a reply") }
  reply
}

///|
let recovery_name : Bytes = b"\x06Rescue\x04TeSt\x00"

///|
let local_opt : Bytes = b"\x00\x00\x29\x04\xd0\x00\x00\x80\x00\x00\x00"

///|
test "one question per standard QUERY, independent A and AAAA transactions" {
  let a = local_packet(recovery_name, 1)
  let aaaa = local_packet(recovery_name, 28)
  let batch = b"\x12\x34\x01\x00\x00\x02\x00\x00\x00\x00\x00\x00" +
    a[12:].to_owned() +
    aaaa[12:].to_owned()
  assert_eq(direct_reply(batch), b"\x12\x34\x81\x01" + Bytes::make(8, 0))
  let empty = b"\x12\x34\x00\x00" + Bytes::make(8, 0)
  assert_eq(direct_reply(empty)[3], 4)
  let other = local_packet(recovery_name, 1, flags=b"\x28\x00")
  assert_eq(direct_reply(other), b"\x12\x34\xa8\x04" + Bytes::make(8, 0))
  assert_eq(@dns.parse(direct_reply(batch)[:]), Ignore)
  assert_eq(@dns.parse(a[:11]), Ignore)
  let framed = b"skip" + aaaa + b"tail"
  guard @dns.parse(framed[4:framed.length() - 4]) is Ask(q) else {
    fail("offset")
  }
  assert_eq(q.id, 0x1234)
  assert_eq(q.packet, aaaa)
  assert_eq(q.name, b"\x06rescue\x04test\x00")
  assert_eq(q.qtype, 28)
  assert_eq(q.qclass, 1)
  assert_eq(q.udp_size, 512)
  assert_false(q.edns)
  assert_eq(local_ask(a).qtype, 1)
}

///|
test "bound query lengths and preserve unknown types as wire values" {
  let data = local_packet(recovery_name, 0xff10)
  for i in 12..<data.length() {
    assert_eq(direct_reply(data[:i].to_owned())[3], 1)
  }
  assert_eq(@dns.parse(Bytes::make(65536, 0)[:]), Ignore)
  assert_eq(local_ask(data).qtype, 0xff10)
  assert_eq(direct_reply(data + b"\x00")[3], 1)
  let label = b"\x3f" + Bytes::make(63, 65)
  let prefix = label + label + label
  let maximum = prefix + b"\x3d" + Bytes::make(61, 90) + b"\x00"
  assert_eq(local_ask(local_packet(maximum, 1)).name.length(), 255)
  for
    invalid in [
      b"\xc0\x0c",
      b"\xc0\x00",
      b"\x40" + Bytes::make(64, 97) + b"\x00",
      prefix + label + b"\x00",
    ] {
    assert_eq(direct_reply(local_packet(invalid, 1))[3], 1)
  }
}

///|
test "EDNS negotiates bounded datagrams and returns a fresh OPT on errors" {
  let low = b"\x00\x00\x29\x00\x80\x00\x00\x00\x00\x00\x00"
  let high = b"\x00\x00\x29\xff\xff\x00\x00\x80\x00\x00\x05\xfa\xce\x00\x01x"
  let small = local_ask(local_packet(recovery_name, 1, extra=low))
  assert_eq(small.udp_size, 512)
  assert_false(small.dnssec_ok)
  let query = local_ask(local_packet(recovery_name, 1, extra=high))
  assert_eq(query.udp_size, @dns.MAX_UDP)
  assert_true(query.dnssec_ok)
  assert_true(query.error(2)[query.question_end:].equal_to_bytes(local_opt))
  let duplicate = query.packet[:11].to_owned() +
    b"\x02" +
    query.packet[12:].to_owned() +
    low
  let error = direct_reply(duplicate)
  assert_eq(error[3], 1)
  assert_eq(error[11], 1)
  assert_true(error[query.question_end:].equal_to_bytes(local_opt))
  let future = b"\x00\x00\x29\x04\xd0\x00\x01\x00\x00\x00\x00"
  let badvers = direct_reply(local_packet(recovery_name, 1, extra=future))
  assert_eq(badvers[3], 0)
  assert_true(
    badvers[query.question_end:].equal_to_bytes(
      b"\x00\x00\x29\x04\xd0\x01\x00\x00\x00\x00\x00",
    ),
  )
  for
    invalid in [
      b"\x00\x00\x29",
      low + b"\x00",
      b"\x00\x00\x29\x04\xd0\x00\x00\x00\x00\x00\x02\x01\x02",
      b"\x00\x00\x29\x04\xd0\x00\x00\x00\x00\x00\x04\x01\x02\x00\x01",
    ] {
    assert_eq(direct_reply(local_packet(recovery_name, 1, extra=invalid))[3], 1)
  }
}
