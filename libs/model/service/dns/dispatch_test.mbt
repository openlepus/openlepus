///|
test "a local-only listener and Rescue return the same bytes without upstream work" {
  let f = @dns.Forwarder::new(None, 1, 1, 500L).unwrap()
  let records = [@dns.Record::new("rescue.test", A(0x0a00020fU)).unwrap()]
  for tcp in [false, true] {
    for
      packet in [
        local_packet(recovery_name, 1),
        local_packet(recovery_name, 28),
        local_packet(b"\x07outside\x07example\x00", 1),
        local_packet(b"\x05ready\x09openlepus\x04test\x00", 16),
        local_packet(recovery_name, 1, flags=b"\x28\x00"),
      ] {
      guard f.dispatch(@dns.parse(packet), records[:], tcp~, recursive=false)
        is Ready(pending) else {
        fail("unexpected local dispatch")
      }
      let reply = pending.for_write(records[:]).unwrap()
      assert_eq(@dns.local_reply(packet[:], records[:], tcp~), Some(reply))
      assert_true(
        f.dispatch(@dns.parse(reply), records[:], tcp~, recursive=false) is Drop,
      )
    }
  }
  // Neither the health probe nor a parser error counts as client traffic.
  assert_eq(f.stats().queries, 6UL)
  assert_eq(f.stats().local_hits, 2UL)
  assert_eq(f.stats().last_result, None)
}

///|
test "a wired question enters the forwarder only if recursion was requested" {
  let f = @dns.Forwarder::new(None, 1, 1, 500L).unwrap()
  let name = b"\x07outside\x07example\x00"
  let direct = local_packet(name, 1, flags=b"\x00\x00")
  guard f.dispatch(@dns.parse(direct), [], tcp=false, recursive=true)
    is Ready(Fixed(reply)) else {
    fail("expected refusal")
  }
  assert_eq(reply[3], 0x85) // REFUSED, recursion available
  let packet = local_packet(name, 1)
  guard f.dispatch(@dns.parse(packet), [], tcp=false, recursive=true)
    is Forward(q) else {
    fail("expected a forwardable question")
  }
  assert_eq(f.stats().queries, 1UL)
  assert_eq(q.packet, packet)
  // With the resolver temporarily absent, begin returns SERVFAIL with RA.
  assert_eq(replied(f.begin(q, false, 1, 0L))[3], 0x82)
  assert_eq(f.stats().queries, 2UL)
  assert_eq(f.stats().local_hits, 0UL)
}

///|
test "queued lease names are refreshed without counting a second question" {
  let f = @dns.Forwarder::new(None, 1, 1, 500L).unwrap()
  let request = @dns.parse(local_packet(b"\x04desk\x03lan\x04test\x00", 1))
  let missing : @dns.LeaseView = { version: 1UL, index: None, }
  let present : @dns.LeaseView = {
    version: 2UL,
    index: @dns.LanNames::new([("desk", 0x0a2a0064U)]),
  }
  guard f.dispatch(request, [], tcp=true, recursive=true, leases=missing)
    is Ready(first) &&
    f.dispatch(request, [], tcp=true, recursive=true, leases=present)
    is Ready(second) else {
    fail("expected LAN answers")
  }
  let absent = first.for_write([], leases=missing).unwrap()
  let assigned = second.for_write([], leases=present).unwrap()
  assert_eq(absent[3], 0x83)
  assert_true(assigned.has_suffix(b"\x0a\x2a\x00\x64"))
  assert_eq(first.for_write([], leases=present), Some(assigned))
  assert_eq(second.for_write([]), Some(absent))
  assert_eq(f.stats().queries, 2UL)
  assert_eq(f.stats().local_hits, 1UL)
}
