///|
let desk : Bytes = b"\x04DeSk\x03Lan\x04Test\x00"

///|
test "short and qualified lease names yield the same zero-TTL IN A on both transports" {
  for name in ["Desk", "DESK.lan.test", "desk.LAN.Test."] {
    let leased = @dns.LanNames::new([(name, 0x0a2a0064U)]).unwrap()
    for tcp in [true, false] {
      for kind in [1, 255] {
        let query = local_ask(local_packet(desk, kind))
        assert_true(query.is_lan())
        let reply = query.answer_local([], leased~, tcp~).unwrap()
        assert_eq(reply[7], 1)
        assert_eq(reply[12:query.question_end], query.packet[12:])
        assert_true(
          reply[query.question_end:].equal_to_bytes(
            b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x00\x00\x04\x0a\x2a\x00\x64",
          ),
        )
      }
      for owner in [desk, b"\x03lan\x04test\x00"] {
        let query = local_ask(local_packet(owner, 28))
        let nodata = query.answer_local([], leased~, tcp~).unwrap()
        assert_eq(nodata[3], 0)
        assert_eq(nodata[7], 0)
      }
    }
    for owner in [b"\x04desk\x00", b"\x04desk\x04home\x04arpa\x00"] {
      let query = local_ask(local_packet(owner, 1))
      assert_false(query.is_lan())
      assert_eq(query.answer_local([], leased~, tcp=false), None)
    }
  }
}

///|
test "displayable hostnames grant neither arbitrary subdomains nor fixture or rescue records" {
  let candidates = [
    "",
    "*",
    "desk.",
    "desk..",
    ".desk",
    "desk..lan.test",
    "desk.home.arpa",
    "desk.lan.test.evil",
    "desk.xlan.test",
    "desk.sub.lan.test",
    "desk.x",
    "a.desk",
    "desk_",
    "déSk",
    "-desk",
    "desk-",
    "a b",
    "d\\esk",
    "ready.openlepus.test",
    "origin.test",
    "rescue.test",
    "a".repeat(64),
  ]
  // With no allowed label, even the zone apex remains a negative answer.
  let leased = @dns.LanNames::new(
    candidates.map(name => (name, 0x0a2a0064U))[:],
  ).unwrap()
  for
    name in [
      desk, b"\x03lan\x04test\x00", b"\x05ready\x09openlepus\x04test\x00", b"\x06origin\x04test\x00",
      recovery_name,
    ] {
    let q = local_ask(local_packet(name, 1))
    assert_eq(q.answer_local([], leased~, tcp=false).unwrap()[3], 3)
  }
  let edge = "a".repeat(63)
  let max = @dns.LanNames::new([(edge + ".lan.test.", 0x0a2a0064U)]).unwrap()
  let owner = b"\x3f" + Bytes::make(63, b'a') + b"\x03lan\x04test\x00"
  let q = local_ask(local_packet(owner, 1))
  assert_eq(q.answer_local([], leased=max, tcp=false).unwrap()[7], 1)
  // The raw suffix is present inside a single binary label.
  let embedded = local_ask(local_packet(b"\x0ax\x03lan\x04test\x00", 1))
  assert_false(embedded.is_lan())
}

///|
test "a configured owner wins all types and ambiguous dynamic names stay hidden" {
  let q = local_ask(local_packet(desk, 1))
  let a = ("Desk", 0x0a2a0064U)
  let b = ("DESK.lan.test.", 0x0a2a0065U)
  for rows in [[a, b], [b, a, b], [a, b, a]] {
    let leased = @dns.LanNames::new(rows[:]).unwrap()
    assert_eq(q.answer_local([], leased~, tcp=false).unwrap()[3], 3)
  }
  let leased = @dns.LanNames::new([a, a]).unwrap()
  assert_eq(q.answer_local([], leased~, tcp=false).unwrap()[7], 1)
  let configured = @dns.Record::new("DESK.lan.test", A(0xc0000201U)).unwrap()
  let reply = q.answer_local([configured], leased~, tcp=false).unwrap()
  assert_eq(reply[7], 1)
  assert_true(reply[reply.length() - 4:].equal_to_bytes(b"\xc0\x00\x02\x01"))
  let txt = @dns.Record::new("desk.lan.test.", Txt(b"fixed")).unwrap()
  let nodata = q.answer_local([txt], leased~, tcp=false).unwrap()
  assert_eq(nodata[3], 0)
  assert_eq(nodata[7], 0)
}

///|
test "the full lease store and the full configured table can be used together" {
  let rows = Array::makei(4096, i => {
    ("host\{i}", 0x0a000001U + i.reinterpret_as_uint())
  })
  let leased = @dns.LanNames::new(rows[:]).unwrap()
  let records = Array::makei(64, i => {
    @dns.Record::new("alias\{i}.test", Txt(b"fixed")).unwrap()
  })
  let q = local_ask(local_packet(b"\x08host4095\x03lan\x04test\x00", 1))
  let reply = q.answer_local(records[:], leased~, tcp=false).unwrap()
  assert_eq(reply[7], 1)
  assert_true(reply[reply.length() - 4:].equal_to_bytes(b"\x0a\x00\x10\x00"))
  rows.push(("extra", 0x0a001001U))
  assert_true(@dns.LanNames::new(rows[:]) is None)
}
