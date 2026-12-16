///|
test "the nonrecursive readiness marker matches the existing Linux probe" {
  let name = b"\x05ready\x09openlepus\x04test\x00"
  let packet = local_packet(name, 16, flags=b"\x00\x00")
  let query = local_ask(packet)
  let marker = @dns.Record::new("ready.openlepus.test", Txt(b"wired")).unwrap()
  let reply = query.answer_local([marker], tcp=false, recursive=true).unwrap()
  let expected = b"\x12\x34\x84\x80\x00\x01\x00\x01\x00\x00\x00\x00" +
    name +
    b"\x00\x10\x00\x01\xc0\x0c\x00\x10\x00\x01\x00\x00\x00\x00\x00\x06\x05wired"
  assert_eq(reply, expected)
  assert_eq(query.answer_local([marker], tcp=true, recursive=true), Some(reply))
}

///|
test "offline recovery distinguishes A, AAAA NODATA, NXDOMAIN and external names" {
  let ip = @dns.Record::new("RESCUE.test.", A(0xc0000201U), ttl=300U).unwrap()
  let query = local_ask(local_packet(recovery_name, 1))
  let reply = query.answer_local([ip], tcp=false).unwrap()
  assert_eq(reply[2], 0x85) // authoritative, recursion desired
  assert_eq(reply[3], 0) // recursion unavailable
  assert_true(
    reply[12:query.question_end].equal_to_bytes(query.packet[12:].to_owned()),
  )
  assert_true(
    reply[query.question_end:].equal_to_bytes(
      b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x01\x2c\x00\x04\xc0\x00\x02\x01",
    ),
  )
  for qtype in [28, 16, 65000] {
    let other = local_ask(local_packet(recovery_name, qtype))
    let nodata = other.answer_local([ip], tcp=false).unwrap()
    assert_eq(nodata[3], 0)
    assert_true(nodata[6:12].equal_to_bytes(Bytes::make(6, 0)))
  }
  let miss = local_ask(local_packet(b"\x03www\x04test\x00", 1))
  assert_eq(miss.answer_local([ip], tcp=false).unwrap()[3], 3)
  // The embedded length byte in this six-byte label is ordinary data.
  for name in [b"\x06x\x04test\x00", b"\x04test\x03org\x00", b"\x00"] {
    let external = local_ask(local_packet(name, 1))
    assert_eq(external.answer_local([ip], tcp=false), None)
    assert_eq(external.error(5, recursive=false)[3], 5)
  }
  let other_class = local_ask(local_packet(recovery_name, 1, qclass=3))
  assert_eq(other_class.answer_local([ip], tcp=false).unwrap()[3], 5)
}

///|
test "configured descendants establish empty non-terminals only in the test zone" {
  let records = [
    @dns.Record::new("ready.openlepus.test", Txt(b"wired")).unwrap(),
    @dns.Record::new("www.example", A(0xc0000201U)).unwrap(),
  ]
  for name in [b"\x04test\x00", b"\x09OpenLepus\x04TeSt\x00"] {
    for kind in [1, 28, 255] {
      let q = local_ask(local_packet(name, kind))
      for tcp in [false, true] {
        let reply = q.answer_local(records[:], tcp~).unwrap()
        assert_eq(
          reply[2:12].to_owned(),
          b"\x85\x00\x00\x01\x00\x00\x00\x00\x00\x00",
        )
        assert_eq(reply[12:], q.packet[12:])
      }
      assert_eq(q.answer_local([], tcp=false).unwrap()[3], 3)
    }
  }
  for name in [b"\x07example\x00", b"\x00"] {
    let q = local_ask(local_packet(name, 1))
    assert_eq(q.answer_local(records[:], tcp=false), None)
  }
}

///|
test "configured IPv6 data has exactly sixteen octets and the lab record is opt-in" {
  let addr = b"\x20\x01\x0d\xb8" + Bytes::make(11, 0) + b"\x01"
  let ip6 = @dns.Record::new("rescue.test", Aaaa(addr)).unwrap()
  let ipv6 = local_ask(local_packet(recovery_name, 28, extra=local_opt))
  let result = ipv6.answer_local([ip6], tcp=true).unwrap()
  let expected = b"\xc0\x0c\x00\x1c\x00\x01\x00\x00\x00\x00\x00\x10" +
    addr +
    local_opt
  assert_true(result[ipv6.question_end:].equal_to_bytes(expected))
  let lab = local_ask(local_packet(b"\x06origin\x04test\x00", 1))
  let origin = @dns.Record::new("origin.test", A(0xc0000201U)).unwrap()
  assert_eq(lab.answer_local([ip6], tcp=false).unwrap()[3], 3)
  assert_eq(lab.answer_local([origin], tcp=false).unwrap()[3], 0)
}

///|
test "cap configured names, record sizes and work per request" {
  for
    name in [
      "",
      ".",
      "a..test",
      "a..",
      "bad name",
      "a\\b",
      "réseau",
      "a".repeat(64),
      "a".repeat(255),
    ] {
    assert_eq(@dns.Record::new(name, A(0U)), None)
  }
  assert_eq(@dns.Record::new("a", Aaaa(Bytes::make(15, 0))), None)
  assert_eq(@dns.Record::new("a", Txt(Bytes::make(256, 0))), None)
  assert_eq(@dns.Record::new("a", A(0U), ttl=0x80000000U), None)
  let item = @dns.Record::new("rescue.test", A(0xc0000201U)).unwrap()
  let excessive = Array::make(65, item)
  let query = local_ask(local_packet(recovery_name, 1))
  assert_eq(query.answer_local(excessive[:], tcp=false).unwrap()[3], 2)
}

///|
test "whole TXT sets truncate on UDP and survive larger EDNS and direct TCP" {
  let first = @dns.Record::new("rescue.test", Txt(Bytes::make(255, 65))).unwrap()
  let second = @dns.Record::new("rescue.test", Txt(Bytes::make(255, 66))).unwrap()
  let low = b"\x00\x00\x29\x00\x80\x00\x00\x80\x00\x00\x00"
  for extra in [b"", low] {
    let q = local_ask(local_packet(recovery_name, 16, extra~))
    let small = q.answer_local([first, second], tcp=false).unwrap()
    assert_eq(small[2], 0x87)
    assert_eq(small[7], 0)
    assert_eq(small[11], if q.edns { 1 } else { 0 })
    assert_true(
      small[q.question_end:].equal_to_bytes(
        if q.edns {
          local_opt
        } else {
          b""
        },
      ),
    )
    let stream = q.answer_local([first, second], tcp=true).unwrap()
    assert_eq(stream[2], 0x85)
    assert_eq(stream[7], 2)
    assert_true(stream.length() > 512)
  }
  let broad = local_ask(local_packet(recovery_name, 255, extra=local_opt))
  assert_eq(broad.answer_local([first, second], tcp=false).unwrap()[7], 2)
}

///|
test "local A answers use the shortest TTL only for this owner and type" {
  let rows = [
    @dns.Record::new("rescue.test", A(0xc0000201U), ttl=3600U).unwrap(),
    @dns.Record::new("other.test", A(0xc0000203U)).unwrap(),
    @dns.Record::new("rescue.test", Txt(b"ready")).unwrap(),
    @dns.Record::new("RESCUE.test.", A(0xc0000202U), ttl=300U).unwrap(),
  ]
  let q = local_ask(local_packet(recovery_name, 1))
  let answer = q.answer_local(rows[:], tcp=false).unwrap()
  let prefix = b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x01\x2c\x00\x04\xc0\x00\x02"
  assert_eq(answer[7], 2)
  assert_eq(
    answer[q.question_end:].to_owned(),
    prefix + b"\x01" + prefix + b"\x02",
  )
}

///|
test "local ANY answers keep independent A, AAAA and zero-lived TXT sets" {
  let v6 = Bytes::make(15, 0)
  let rows = [
    @dns.Record::new("rescue.test", A(0xc0000201U), ttl=5U).unwrap(),
    @dns.Record::new("rescue.test", Aaaa(v6 + b"\x01"), ttl=60U).unwrap(),
    @dns.Record::new("rescue.test", Txt(b"x"), ttl=10U).unwrap(),
    @dns.Record::new("rescue.test", A(0xc0000202U), ttl=30U).unwrap(),
    @dns.Record::new("rescue.test", Aaaa(v6 + b"\x02"), ttl=40U).unwrap(),
    @dns.Record::new("rescue.test", Txt(b"y")).unwrap(),
  ]
  let q = local_ask(local_packet(recovery_name, 255))
  let answer = q.answer_local(rows[:], tcp=true).unwrap()
  let a = b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x05\x00\x04\xc0\x00\x02"
  let aaaa = b"\xc0\x0c\x00\x1c\x00\x01\x00\x00\x00\x28\x00\x10" + v6
  let txt = b"\xc0\x0c\x00\x10\x00\x01\x00\x00\x00\x00\x00\x02\x01"
  let expected = a +
    b"\x01" +
    aaaa +
    b"\x01" +
    txt +
    b"x" +
    a +
    b"\x02" +
    aaaa +
    b"\x02" +
    txt +
    b"y"
  assert_eq(answer[7], 6)
  assert_eq(answer[q.question_end:].to_owned(), expected)
}
