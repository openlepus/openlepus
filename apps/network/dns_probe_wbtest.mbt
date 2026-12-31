///|
fn wired_answer(id : BytesView) -> Bytes {
  id.to_owned() +
  b"\x84\x80\x00\x01\x00\x01\x00\x00\x00\x00" +
  b"\x05ready\x09openlepus\x04test\x00\x00\x10\x00\x01" +
  b"\xc0\x0c\x00\x10\x00\x01\x00\x00\x00\x00\x00\x06\x05wired"
}

///|
test "only the exact single local TXT answer is evidence" {
  let query = dns_request(0x1234)
  let answer = wired_answer(b"\x12\x34")
  assert_eq(query[:2], b"\x12\x34"[:])
  assert_true(dns_answer(answer, query, Daemon::LanDns.dns_marker()))
  assert_false(dns_answer(answer, query, Daemon::RadioDns.dns_marker()))
  let full = query.length()
  let uncompressed = answer[:full].to_owned() +
    b"\x05ready\x09openlepus\x04test\x00" +
    answer[full + 2:full + 10].to_owned() +
    b"\x00\x09\x08wireless"
  assert_true(dns_answer(uncompressed, query, Daemon::RadioDns.dns_marker()))
  for n in 0..<answer.length() {
    assert_false(dns_answer(answer[:n].to_owned(), query, "wired"))
  }
  // ID, flags, counts, question, name pointer, type, class and lengths.
  for i in 0..<answer.length() {
    if i >= full + 6 && i < full + 10 {
      continue // TTL has no bearing on a reply to a new transaction.
    }
    let changed = Bytes::makei(answer.length(), n => {
      if n == i {
        answer[n] ^ 1
      } else {
        answer[n]
      }
    })
    assert_false(dns_answer(changed, query, "wired"))
  }
  assert_false(dns_answer(answer + b"extra", query, "wired"))
}

///|
async test "a local UDP transaction distinguishes a reply, silence and a refused port" {
  @async.with_timeout(3000, () => {
    let peer = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer peer.close()
    let addr = peer.local_addr()
    @async.with_task_group(group => {
      let task = group.spawn(() => query_dns(addr, "wired"))
      let (query, source) = peer.recv()
      assert_eq(query[2:], dns_request(0)[2:])
      peer.send(wired_answer(query[:2]), source)
      assert_eq(task.wait(), Ready)
    })
    assert_eq(@async.with_timeout_opt(50, () => query_dns(addr, "wired")), None)
    // Keep the destination reserved by a socket connected to a different
    // peer. Linux rejects our probe without a close-and-rebind race.
    let reserved = @socket.UdpClient(addr)
    defer reserved.close()
    assert_eq(query_dns(reserved.local_addr(), "wired"), Drifted)
  })
}

///|
test "repeated stops require one previously responsive DNS child" {
  let tail = " 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 123 20"
  let stat = "42 (dns) name) T" + tail
  assert_eq(probe_process(stat, 42), Some((123UL, true)))
  assert_eq(probe_process(stat, 43), None)
  assert_eq(probe_process("42 (dns) T 0", 42), None)
  for state in ["D", "t", "Z"] {
    assert_eq(probe_process("42 (dns) T name) " + state + tail, 42), None)
  }
  assert_true(DnsWatch::Starting.miss(123UL, 0L) is Starting)
  let first = DnsWatch::Armed.miss(123UL, 0L)
  let second = first.miss(123UL, 2500L)
  assert_true(second is Paused(_, _, 2))
  assert_true(second.miss(123UL, 7000L) is Paused(_, _, 3))
  assert_true(second.miss(124UL, 7000L) is Paused(_, _, 1))
  assert_true(second.miss(123UL, 2600L) is Paused(_, _, 1))
  assert_true(second.miss(123UL, 35000L) is Paused(_, _, 1))
}

///|
test "a DNS timeout only corroborates a stop within the observation window" {
  assert_eq(dns_timeout_sample(10000L, 9999L), None)
  assert_eq(dns_timeout_sample(10000L, 10499L), None)
  assert_eq(dns_timeout_sample(10000L, 10500L), Some(10500L))
  assert_eq(dns_timeout_sample(10000L, 11000L), Some(11000L))
  assert_eq(dns_timeout_sample(10000L, 11001L), None)
}

///|
test "the watchdog default samples Linux monotonic milliseconds" {
  let before = @linux.Monotonic.milliseconds()
  let sample = @monotonic.now_ms()
  let after = @linux.Monotonic.milliseconds()
  assert_true(before <= sample && sample <= after)
}

///|
async test "a DNS probe loses authority across reload, cancellation and replacement" {
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let services = Listeners::new(Lan, option=Some("native"))
      services.attach(group)
      services.dns.start()
      let old = test_channel(group, services)
      services.channel = Some(old)
      let pid = old.owner.child().pid
      let generation = old.generation
      fn accepted(revision : UInt64) -> Bool raise {
        services.accepts_dns_probe(old, revision, Some(pid), cancelled=false)
      }
      assert_true(accepted(generation))
      assert_false(
        services.accepts_dns_probe(
          old,
          generation,
          Some(pid + 1),
          cancelled=false,
        ),
      )
      assert_false(
        services.accepts_dns_probe(old, generation, Some(pid), cancelled=true),
      )
      services.writing = true
      assert_false(accepted(generation))
      services.writing = false
      old.generation += 1UL
      assert_false(accepted(generation))
      assert_true(accepted(old.generation))
      services.dns.stop()
      assert_false(accepted(old.generation))
      services.dns.start()
      assert_false(accepted(old.generation))
      services.retire(Dns)
      let next = test_channel(group, services)
      services.channel = Some(next)
      assert_false(accepted(old.generation))
      assert_true(next.owner.child().try_wait() is None)
      services.retire(Dns)
    })
  })
}

///|
test "local silence needs sustained backlog growth on one DNS listener" {
  let tail = " 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 123 20"
  for state in ["S", "R"] {
    assert_eq(
      probe_process("42 (dns) " + state + tail, 42),
      Some((123UL, false)),
    )
  }
  let first = Some((7UL, 128U))
  assert_true(DnsWatch::Starting.backlog(42UL, first, 0L) is Starting)
  let watch = DnsWatch::Armed
    .backlog(42UL, first, 0L)
    .backlog(42UL, Some((7UL, 256U)), 2000L)
  let next = Some((7UL, 384U))
  assert_true(watch.backlog(42UL, next, 4000L) is Queued(_, _, _, _, 3))
  for
    (owner, queue, now) in [
      (43UL, next, 4000L),
      (42UL, Some((8UL, 384U)), 4000L),
      (42UL, first, 4000L),
      (42UL, Some((7UL, 256U)), 4000L),
      (42UL, next, 3999L),
      (42UL, next, 34001L),
    ] {
    assert_true(watch.backlog(owner, queue, now) is Queued(_, _, _, _, 1))
  }
  assert_true(watch.backlog(42UL, None, 4000L) is Armed)
  assert_true(watch.backlog(42UL, Some((7UL, 0U)), 4000L) is Armed)
  assert_true(watch.miss(42UL, 4000L) is Paused(_, _, 1))
}
