///|
let question = b"\x00\x00\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x06ResCue\x05local\x00\x00\x01\x00\x01"

///|
fn claimed() -> @dns.Mdns {
  let host = @dns.Mdns::new("rescue.local", 0x0a00020fU, 0UL, 0U).unwrap()
  for t in [0UL, 250UL, 500UL, 750UL, 1750UL] {
    ignore(host.tick(t))
  }
  host
}

///|
test "probe three times before announcing the unique A record and withdraw once" {
  let host = @dns.Mdns::new("rescue.local", 0x0a00020fU, 0UL, 0U).unwrap()
  for t in [0UL, 250UL, 500UL] {
    assert_false(host.owned())
    guard host.tick(t) is Some(Multicast(probe)) else { fail("no probe") }
    assert_eq(probe[4:10].to_owned(), b"\x00\x01\x00\x00\x00\x01")
    assert_eq(host.receive(probe[:], 5353, t), None)
    assert_eq(host.receive(question[:], 5353, t), None)
    assert_eq(host.tick(t + 249UL), None)
  }
  for t in [750UL, 1750UL] {
    guard host.tick(t) is Some(Multicast(reply)) else {
      fail("no announcement")
    }
    assert_true(host.owned())
    assert_eq(
      reply[26:].to_owned(),
      b"\x00\x01\x80\x01\x00\x00\x00\x78\x00\x04\x0a\x00\x02\x0f",
    )
  }
  assert_eq(host.tick(3000UL), None)
  guard host.withdraw() is Some(Multicast(bye)) else { fail("no goodbye") }
  assert_eq(bye[30:34].to_owned(), b"\x00\x00\x00\x00")
  assert_eq(host.withdraw(), None)
  assert_eq(host.receive(question[:], 5353, 4000UL), None)
}

///|
test "multicast rate, unicast preference and legacy transaction" {
  let host = claimed()
  let qu = question[:question.length() - 2].to_owned() + b"\x80\x01"
  assert_eq(host.receive(question[:], 5353, 2749UL), None)
  assert_true(host.receive(question[:], 5353, 2750UL) is Some(Multicast(_)))
  assert_true(host.receive(qu[:], 5353, 2751UL) is Some(Unicast(_)))
  assert_true(host.receive(qu[:], 5353, 32750UL) is Some(Multicast(_)))
  let legacy = b"\xab\xcd" + question[2:].to_owned()
  guard host.receive(legacy[:], 47001, 32751UL) is Some(Unicast(answer)) else {
    fail("legacy")
  }
  assert_eq(answer[:8].to_owned(), b"\xab\xcd\x84\x00\x00\x01\x00\x01")
  assert_eq(answer[12:question.length()].to_owned(), question[12:].to_owned())
  assert_eq(
    answer[answer.length() - 12:].to_owned(),
    b"\x00\x01\x00\x00\x00\x0a\x00\x04\x0a\x00\x02\x0f",
  )
}

///|
test "known answer suppression and complete packet validation before conflict" {
  let host = claimed()
  let record = b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x3c\x00\x04\x0a\x00\x02\x0f"
  let known = b"\x00\x00\x00\x00\x00\x01\x00\x01" +
    question[8:].to_owned() +
    record
  assert_eq(host.receive(known[:], 5353, 3000UL), None)
  let other = @dns.Mdns::new("rescue.local", 0x0a000210U, 0UL, 0U).unwrap()
  for t in [0UL, 250UL, 500UL] {
    assert_false(other.owned())
    ignore(other.tick(t))
  }
  guard other.tick(750UL) is Some(Multicast(reply)) else {
    fail("missing answer")
  }
  for n in 0..<reply.length() {
    assert_eq(host.receive(reply[:n], 5353, 3000UL), None)
    assert_false(host.conflict())
  }
  assert_eq(host.receive((reply + b"\x00")[:], 5353, 3000UL), None)
  assert_true(host.receive(question[:], 5353, 3000UL) is Some(Multicast(_)))
  assert_eq(host.receive(reply[:], 5353, 4000UL), None)
  assert_true(host.conflict())
  assert_eq(host.receive(question[:], 5353, 5000UL), None)
}

///|
test "a simultaneous probe yields to the lexicographically later address" {
  let a = @dns.Mdns::new("router.local", 0x0a000201U, 0UL, 0U).unwrap()
  let b = @dns.Mdns::new("router.local", 0x0a000202U, 0UL, 0U).unwrap()
  guard a.tick(0UL) is Some(Multicast(first)) &&
    b.tick(0UL) is Some(Multicast(second)) else {
    fail("no probes")
  }
  ignore(a.receive(second[:], 5353, 1UL))
  ignore(b.receive(first[:], 5353, 1UL))
  assert_true(a.conflict())
  assert_false(b.conflict())
  assert_eq(a.tick(250UL), None)
  assert_true(b.tick(250UL) is Some(Multicast(_)))
}
