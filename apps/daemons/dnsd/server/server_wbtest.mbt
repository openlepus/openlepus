///|
fn test_clock() -> Int64 raise {
  let ms = @env.now().reinterpret_as_int64()
  guard ms >= 0L else { fail("invalid test clock") }
  ms
}

///|
fn query(id : Byte, name : Bytes) -> Bytes {
  b"\x33" +
  Bytes::from_array([id]) +
  b"\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00" +
  name +
  b"\x00\x00\x01\x00\x01"
}

///|
let local_name = b"\x04only\x04test"

///|
let external_name = b"\x04only\x07example"

///|
test "only numeric unicast IPv4 resolver endpoints are eligible" {
  let listen = @socket.Addr::parse("127.0.0.1:53001")
  let target = @socket.Addr::parse("127.0.0.1:53002")
  assert_eq(resolver(target.to_string(), listen), target)
  for
    value in [
      "invalid.example:53002",
      "127.0.0.1",
      "127.0.0.1:0",
      "127.0.0.1:65536",
      "[::1]:53002",
      "0.0.0.0:53002",
      "224.0.0.1:53002",
      "255.255.255.255:53002",
      listen.to_string(),
    ] {
    try resolver(value, listen) catch {
      _ => ()
    } noraise {
      _ => fail("unexpected resolver")
    }
  }
}

///|
/// Select a high loopback port available on both transports.
async fn free_endpoint() -> @socket.Addr {
  for _ in 0..<10 {
    let udp = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer udp.close()
    let address = udp.local_addr()
    guard address.port > 1023 else { continue }
    let tcp = @socket.TcpServer(address) catch {
      err if @async.is_being_cancelled() => raise err
      _ => continue
    }
    defer tcp.close()
    return address
  }
  fail("no dual-transport loopback port")
}

///|
fn test_server(forwarder : @dns.Forwarder, names? : LeaseNames) -> Server raise {
  {
    clock: test_clock,
    listen: @socket.Addr::parse("10.42.0.1:53"),
    records: [],
    names,
    local_only: false,
    forwarder,
    exchanges: @async.Semaphore(INFLIGHT),
    pending: [],
  }
}

///|
async test "a full upstream pool releases all pending reads across repeated cancellation" {
  @async.with_timeout(5000, () => {
    let upstream = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer upstream.close()
    let target = Some(upstream.local_addr().to_string())
    let f = @dns.Forwarder::new(target, 8, INFLIGHT, 5000L).unwrap()
    let server = test_server(f)
    guard @dns.parse(query(7, external_name)[:]) is Ask(q) else {
      fail("invalid fixture")
    }
    for _ in 0..<4 {
      @async.with_task_group(group => {
        for _ in 0..<INFLIGHT {
          group.spawn_bg(() => assert_eq(server.forward(q, false), None))
        }
        for _ in 0..<INFLIGHT {
          ignore(upstream.recv())
        }
        for i in 0..<8 {
          assert_eq(server.forward(q, i % 2 == 0), Some(q.error(2)))
        }
        assert_eq(server.pending.length(), INFLIGHT)
        server.replace(target)
        let fresh = group.spawn(() => server.forward(q, false))
        let (packet, peer) = upstream.recv()
        upstream.send(
          packet[:2].to_owned() + b"\x81\x80" + packet[4:].to_owned(),
          peer,
        )
        assert_true(fresh.wait() is Some(_))
      })
      assert_eq(server.pending.length(), 0)
    }
    assert_eq(f.stats().capacity_rejections, 32UL)
    assert_eq(f.stats().forwarded, 4UL)
    assert_eq(f.stats().last_result, Some(Answer))
  })
}

///|
async test "LAN queries await a replacement table within a bounded refresh window" {
  let settings = @model.Settings::initial()
  let packet = query(7, b"\x04dEsK\x03lan\x04test")
  for tcp in [false, true] {
    let names = LeaseNames::new()
    let f = @dns.Forwarder::new(None, 8, 1, 1000L).unwrap()
    let server = test_server(f, names~)
    fn publish(rows : Array[@model.Lease]) -> Unit {
      names.replace(settings, rows, 0UL, 0UL, 0xffffffffUL)
    }
    let first = peer_name("desk", 100, "4294967295")
    let second = peer_name("DESK", 101, "4294967295")
    publish([first])
    names.refresh()
    assert_true(names.index is None)
    @async.with_task_group(group => {
      let waiting = group.spawn(() => server.answer(packet, tcp~))
      @async.pause()
      publish([second])
      guard waiting.wait() is Some(Leased(bytes, _, _, ..)) else {
        fail("missing refreshed answer")
      }
      assert_true(bytes.has_suffix(b"\x0a\x2a\x00\x65"))
    })
    if !tcp {
      let queued = server.answer(packet, tcp~).unwrap()
      let write = @async.Mutex()
      names.refresh()
      @async.with_task_group(group => {
        let pending = group.spawn(() => {
          server.acquire_writer(write, queued)
          defer write.release()
          server.for_write(queued, f.generation()).unwrap()
        })
        @async.pause()
        write.acquire()
        publish([first])
        write.release()
        assert_true(pending.wait().has_suffix(b"\x0a\x2a\x00\x64"))
      })
    }
    names.refresh()
    guard server.answer(packet, tcp~) is Some(Leased(negative, _, _, ..)) else {
      fail("unbounded refresh")
    }
    assert_eq(negative[3] & 15, 3)
    assert_eq(f.stats().queries, if tcp { 2UL } else { 3UL })
    assert_eq(f.stats().local_hits, if tcp { 1UL } else { 2UL })
  }
}

///|
async test "queued LAN answers use the latest leases exactly once and never cross resolver generations" {
  let settings = @model.Settings::initial()
  let packet = query(7, b"\x04dEsK\x03lan\x04test")
  for tcp in [false, true] {
    let names = LeaseNames::new()
    let f = @dns.Forwarder::new(None, 8, 1, 1000L).unwrap()
    let server = test_server(f, names~)
    // Change the table between lookup and writing, without scheduling
    // races. Keep deadlines beyond the test host's boot clock.
    fn publish(rows : Array[@model.Lease]) -> Unit {
      names.replace(settings, rows, 0UL, 0UL, 0xffffffffUL)
    }
    let first = peer_name("desk", 100, "4294967295")
    let second = peer_name("DESK", 101, "4294967295")
    let generation = f.generation()
    publish([first])
    let released = server.answer(packet, tcp~).unwrap()
    guard released is Leased(old, _, _, ..) else {
      fail("missing local answer")
    }
    assert_true(old.has_suffix(b"\x0a\x2a\x00\x64"))
    publish([])
    let missing = server.for_write(released, generation).unwrap()
    assert_eq(missing[3] & 15, 3)
    assert_eq(missing[7], 0)
    let absent = server.answer(packet, tcp~).unwrap()
    publish([second])
    let assigned = server.for_write(absent, generation).unwrap()
    assert_eq(assigned[12:packet.length()], packet[12:])
    assert_eq(assigned[:2], packet[:2])
    assert_true(assigned.has_suffix(b"\x0a\x2a\x00\x65"))
    let changed = server.answer(packet, tcp~).unwrap()
    publish([first])
    assert_true(
      server
      .for_write(changed, generation)
      .unwrap()
      .has_suffix(b"\x0a\x2a\x00\x64"),
    )
    let obsolete = server.answer(packet, tcp~).unwrap()
    let fixed = server.answer(query(8, local_name), tcp~).unwrap()
    publish([second])
    assert_eq(server.for_write(fixed, generation).unwrap()[3] & 15, 3)
    f.replace(None)
    assert_eq(server.for_write(obsolete, generation), None)
    assert_eq(server.for_write(fixed, generation), None)
    assert_eq(f.stats().queries, 5UL)
    assert_eq(f.stats().local_hits, 3UL)
    assert_eq(f.stats().cache_hits, 0UL)
    assert_eq(f.stats().last_result, None)
  }
}

///|
async test "local-only DNS answers authoritatively and refuses recursion on UDP and TCP" {
  @async.with_timeout(3000, () => {
    let address = free_endpoint()
    let records = [
      @dns.Record::new("ready.openlepus.test", Txt(b"wireless")).unwrap(),
    ]
    let txt = b"\x33\x01\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00" +
      b"\x05ready\x09openlepus\x04test\x00\x00\x10\x00\x01"
    serve(clock=test_clock, address, records, None, local_only=true, forwarder => {
      let udp = @socket.UdpClient(address)
      defer udp.close()
      let tcp = @socket.Tcp::connect(address)
      defer tcp.close()
      for
        (request, flags, count) in [
          (txt, b"\x85\x00", 1),
          (query(2, local_name), b"\x85\x03", 0),
          (query(3, external_name), b"\x81\x05", 0),
        ] {
        udp.send(request)
        let reply = udp.recv()
        tcp.write(frame(request))
        assert_eq(read_frame(tcp), reply)
        assert_eq(reply[:2], request[:2])
        assert_eq(reply[2:4], flags[:])
        assert_eq(reply[7].to_int(), count)
        assert_eq(reply[12:request.length()], request[12:])
        if count == 1 {
          assert_true(reply.has_suffix(b"\x08wireless"))
        }
      }
      let stats = forwarder.stats()
      assert_eq(stats.queries, 4UL)
      assert_eq(stats.local_hits, 0UL)
      assert_eq(stats.refused, 0UL)
      assert_eq(stats.last_result, None)
      assert_false(stats.has_resolver)
    })
  })
}

///|
async test "TCP preserves pipelined frames and missing WAN leases keep recursion available" {
  @async.with_timeout(4000, () => {
    let address = free_endpoint()
    let records = [@dns.Record::new("only.test", A(0xc0000201U)).unwrap()]
    serve(clock=test_clock, address, records, None, forwarder => {
      let client = @socket.Tcp::connect(address)
      defer client.close()
      let mut packets = b""
      for i in 0..<TCP_REQUESTS {
        packets = packets + frame(query(i.to_byte(), local_name))
      }
      client.write(packets[:1])
      @async.pause()
      client.write(packets[1:])
      for i in 0..<TCP_REQUESTS {
        let answer = read_frame(client)
        assert_eq(answer[1], i.to_byte())
        assert_eq(answer[7], 1)
        assert_true(answer.has_suffix(b"\xc0\x00\x02\x01"))
      }
      assert_eq(client.read(), None)
      let udp = @socket.UdpClient(address)
      defer udp.close()
      udp.send(query(0x44, external_name))
      let failed = udp.recv()
      assert_eq(failed[3], 0x82) // RA and SERVFAIL while awaiting a WAN lease
      udp.send(query(0x45, local_name))
      let answer = udp.recv()
      assert_eq(answer[3], 0x80)
      assert_eq(answer[7], 1)
      let stats = forwarder.stats()
      assert_eq(stats.local_hits, 33UL)
      assert_eq(stats.queries, 34UL)
      assert_eq(stats.servfail, 0UL)
      assert_eq(stats.last_ms, None)
    })
  })
}

///|
priv suberror StopFixture

///|
async test "a callback failure cancels incomplete reads and permits immediate rebinding" {
  @async.with_timeout(3000, () => {
    let upstream = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer upstream.close()
    let address = free_endpoint()
    let mut pending : @socket.Tcp? = None
    defer (if pending is Some(client) { client.close() })
    try
      serve(
        clock=test_clock,
        address,
        [],
        Some(upstream.local_addr().to_string()),
        _ => {
          let stream = @socket.Tcp::connect(address)
          pending = Some(stream)
          stream.write(b"\x00")
          let udp = @socket.UdpClient(address)
          defer udp.close()
          udp.send(query(0x11, external_name))
          let (_, _) = upstream.recv()
          raise StopFixture
        },
      )
    catch {
      StopFixture => ()
      err => raise err
    } noraise {
      _ => fail("callback error lost")
    }
    serve(clock=test_clock, address, [], None, _ => {
      let client = @socket.UdpClient(address)
      defer client.close()
      client.send(query(0x12, local_name))
      assert_eq(client.recv()[3] & 15, 3)
    })
  })
}

///|
async test "a connected upstream ignores a different source and mismatched IDs" {
  @async.with_timeout(3000, () => {
    let loopback = @socket.Addr::parse("127.0.0.1:0")
    let upstream = @socket.UdpServer(loopback)
    defer upstream.close()
    let other = @socket.UdpServer(loopback)
    defer other.close()
    let address = free_endpoint()
    serve(
      clock=test_clock,
      address,
      [],
      Some(upstream.local_addr().to_string()),
      _ => {
        let client = @socket.UdpClient(address)
        defer client.close()
        let question = query(0x22, external_name)
        client.send(question)
        let (packet, peer) = upstream.recv()
        assert_eq(packet[2:], question[2:])
        assert_true(peer.port > 1023 && peer.port != address.port)
        let valid = packet[:2].to_owned() + b"\x81\x80" + packet[4:].to_owned()
        let invalid = packet[:2].to_owned() +
          b"\x81\x85" +
          packet[4:].to_owned()
        other.send(invalid, peer)
        upstream.send(
          Bytes::from_array([invalid[0] ^ 1]) + invalid[1:].to_owned(),
          peer,
        )
        upstream.send(valid, peer)
        assert_eq(client.recv(), question[:2].to_owned() + valid[2:].to_owned())
      },
    )
  })
}

///|
async test "replacement joins silent UDP and TCP retries before acknowledging a reload" {
  @async.with_timeout(3000, () => {
    let upstream = @socket.UdpServer(free_endpoint())
    defer upstream.close()
    let tcp = @socket.TcpServer(upstream.local_addr())
    defer tcp.close()
    let address = free_endpoint()
    let target = Some(upstream.local_addr().to_string())
    serve(clock=test_clock, address, [], target, server => {
      let client = @socket.UdpClient(address)
      defer client.close()
      for id in b"\x01\x02\x03" {
        client.send(query(id, external_name))
        let (question, peer) = upstream.recv()
        assert_eq(server.pending.length(), 1)
        let task = server.pending[0]
        let retry = if id == 2 {
          upstream.send(
            question[:2].to_owned() + b"\x83\x80" + question[4:].to_owned(),
            peer,
          )
          Some(tcp.accept())
        } else {
          None
        }
        defer (if retry is Some(stream) { stream.close() })
        if retry is Some(stream) {
          assert_eq(read_frame(stream), question)
          assert_eq(server.pending.length(), 1)
          assert_true(physical_equal(server.pending[0], task))
        }
        @async.with_timeout(500, () => server.replace(target))
        if retry is Some(stream) {
          assert_eq(stream.read(), None)
        }
        // No subsequent request or timeout may be needed to release the port.
        let probe = @socket.UdpServer(peer)
        probe.close()
        try task.wait() catch {
          @async.WaitedTaskAlreadyCancelled => ()
          err => raise err
        } noraise {
          _ => fail("retired exchange was not cancelled")
        }
        assert_eq(server.stats().timeouts, 0UL)
      }
      client.send(query(4, local_name))
      let reply = client.recv()
      assert_eq(reply[1], 4)
      assert_eq(reply[3] & 15, 3)
      assert_eq(server.pending.length(), 0)
    })
  })
}

///|
async test "a silent primary switches once and a cache hit cannot renew the live answer" {
  @async.with_timeout(5000, () => {
    let loopback = @socket.Addr::parse("127.0.0.1:0")
    let primary = @socket.UdpServer(loopback)
    defer primary.close()
    let backup = @socket.UdpServer(loopback)
    defer backup.close()
    let address = free_endpoint()
    let first = Some(primary.local_addr().to_string())
    let alternate = backup.local_addr().to_string()
    serve(clock=test_clock, address, [], first, alternate~, f => {
      let client = @socket.UdpClient(address)
      defer client.close()
      let question = query(0x44, external_name)
      client.send(question)
      let (old, peer) = primary.recv()
      let (next, second) = backup.recv()
      assert_eq(next[2:], question[2:])
      assert_eq(f.stats().last_result, None)
      let stale = old[:2].to_owned() + b"\x81\x85" + old[4:].to_owned()
      primary.send(stale, peer)
      let good = b"\x81\x80\x00\x01\x00\x01\x00\x00\x00\x00" +
        next[12:].to_owned() +
        b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x1e\x00\x04\xc0\x00\x02\x08"
      backup.send(next[:2].to_owned() + good, second)
      let result = client.recv()
      assert_eq(result, question[:2].to_owned() + good)
      let live = f.stats()
      assert_eq(live.queries, 1UL)
      assert_eq(live.timeouts, 1UL)
      assert_eq(live.refused, 0UL)
      assert_eq(live.last_result, Some(Answer))
      assert_eq(live.alternate_successes, 1UL)
      let tcp = @socket.Tcp::connect(address)
      defer tcp.close()
      tcp.write(frame(query(0x45, external_name)))
      let hit = read_frame(tcp)
      assert_eq(hit[1], 0x45)
      assert_true(hit.has_suffix(b"\xc0\x00\x02\x08"))
      assert_eq(f.stats().last_ms, live.last_ms)
      assert_eq(f.stats().cache_hits, 1UL)
      assert_eq(f.stats().queries, 2UL)
      f.replace(None)
      client.send(question)
      assert_eq(client.recv()[3], 0x82)
      assert_eq(f.stats().servfail, 0UL)
      assert_eq(f.stats().last_ms, None)
      assert_false(f.stats().has_resolver)
    })
  })
}

///|
async test "a TCP retry uses the same transport and reports only the final live result" {
  @async.with_timeout(4000, () => {
    let loopback = @socket.Addr::parse("127.0.0.1:0")
    let primary = @socket.TcpServer(loopback)
    defer primary.close()
    let backup = @socket.TcpServer(loopback)
    defer backup.close()
    let address = free_endpoint()
    let first = Some(primary.local_addr().to_string())
    let alternate = backup.local_addr().to_string()
    serve(clock=test_clock, address, [], first, alternate~, f => {
      let tcp = @socket.Tcp::connect(address)
      defer tcp.close()
      tcp.write(frame(query(1, external_name)))
      let p = primary.accept()
      defer p.close()
      let question = read_frame(p)
      assert_eq(f.pending.length(), 1)
      let owner = f.pending[0]
      p.write(
        frame(question[:2].to_owned() + b"\x81\x82" + question[4:].to_owned()),
      )
      let s = backup.accept()
      defer s.close()
      let retry = read_frame(s)
      assert_eq(f.pending.length(), 1)
      assert_true(physical_equal(f.pending[0], owner))
      assert_eq(retry[2:], question[2:])
      assert_eq(f.stats().last_ms, None)
      s.write(frame(retry[:2].to_owned() + b"\x81\x85" + retry[4:].to_owned()))
      assert_eq(read_frame(tcp)[3], 0x85)
      assert_eq(f.pending.length(), 0)
      let stats = f.stats()
      assert_eq(stats.queries, 1UL)
      assert_eq(stats.servfail, 1UL)
      assert_eq(stats.refused, 1UL)
      assert_eq(stats.last_result, Some(Refused))
      assert_eq(stats.alternate_attempts, 1UL)
      assert_eq(stats.alternate_successes, 0UL)
      tcp.write(frame(query(2, external_name)))
      let suppressed = read_frame(tcp)
      assert_eq(suppressed[1], 2)
      assert_eq(suppressed[3], 0x85)
      assert_eq(f.stats().queries, 2UL)
      assert_eq(f.stats().cache_hits, 0UL)
      assert_eq(f.stats().last_ms, stats.last_ms)
      assert_eq(f.stats().refused, 1UL)
    })
  })
}

///|
async test "stalled TCP frames expire without consuming the UDP budget" {
  @async.with_timeout(FRAME_MS + 3000, () => {
    let address = free_endpoint()
    serve(clock=test_clock, address, [], None, _ => {
      let idle : Array[@socket.Tcp] = []
      defer (for stream in idle {
        stream.close()
      })
      for i in 0..<TCP_CLIENTS {
        let stream = @socket.Tcp::connect(address)
        idle.push(stream)
        // Some peers stop before a complete length, others midway through
        // the body. Both consume the same single frame deadline.
        stream.write(if i % 2 == 0 { b"\x00" } else { b"\x00\x20\x01" })
      }
      let udp = @socket.UdpClient(address)
      defer udp.close()
      udp.send(query(0x77, local_name))
      assert_eq(udp.recv()[3] & 15, 3)
      for stream in idle {
        assert_eq(stream.read(), None)
      }
      let next = @socket.Tcp::connect(address)
      defer next.close()
      next.write(frame(query(0x78, local_name)))
      assert_eq(read_frame(next)[3] & 15, 3)
    })
  })
}
