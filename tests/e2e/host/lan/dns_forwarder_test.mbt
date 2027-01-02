///|
struct Upstream {
  query : Bytes
  tcp : Bool
  send : async (Bytes) -> Unit
}

///|
struct Resolver {
  tcp : @socket.TcpServer
  udp : @socket.UdpServer
  pending : Array[Upstream]
  mut connected : Int32
}

///|
async fn endpoints() -> Resolver {
  for _ in 0..<10 {
    let tcp = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    let udp = @socket.UdpServer(tcp.local_addr()) catch {
      err if @async.is_being_cancelled() => raise err
      _ => {
        tcp.close()
        continue
      }
    }
    return { tcp, udp, pending: [], connected: 0, }
  }
  fail("cannot reserve both loopback transports")
}

///|
fn Resolver::close(self : Resolver) -> Unit {
  self.tcp.close()
  self.udp.close()
}

///|
fn framed(packet : Bytes) -> Bytes {
  @lab.join_bytes([@lab.word(packet.length()), packet])
}

///|
async fn dns_read(socket : @socket.Tcp) -> Bytes {
  let size = @lab.u16(socket.read_exactly(2), 0)
  socket.read_exactly(size)
}

///|
fn Resolver::listen(self : Resolver, group : @async.TaskGroup) -> Unit {
  group.spawn_bg(no_wait=true, () => {
    for ;; {
      let (query, peer) = self.udp.recv()
      assert_true(peer.to_string().has_prefix("127.0.0.1:"))
      self.pending.push({
        query,
        tcp: false,
        send: bytes => self.udp.send(bytes, peer),
      })
    }
  })
  group.spawn_bg(no_wait=true, () => {
    for ;; {
      let socket = self.tcp.accept()
      group.spawn_bg(no_wait=true, () => {
        self.connected += 1
        defer {
          self.connected -= 1
          socket.close()
        }
        while socket.peek() is Some(_) {
          let query = dns_read(socket)
          self.pending.push({
            query,
            tcp: true,
            send: bytes => socket.write(framed(bytes)),
          })
        }
      })
    }
  })
}

///|
async fn Resolver::take(
  self : Resolver,
  q : Bytes,
  tcp~ : Bool = false,
) -> Upstream {
  @async.with_timeout(3000, () => {
    for ;; {
      for i, r in self.pending {
        if r.query[2:] == q[2:] {
          assert_eq(r.tcp, tcp)
          ignore(self.pending.remove(i))
          return r
        }
      }
      @async.sleep(1)
    }
  })
}

///|
fn long(n : Int32) -> Bytes {
  @lab.join_bytes([@lab.word(n >> 16), @lab.word(n)])
}

///|
fn ipv4(n : Int32, ttl~ : Int32 = 60) -> Bytes {
  @network.dns_record(1, Bytes::from_array([192, 0, 2, n.to_byte()]), ttl~)
}

///|
fn soa(ttl : Int32) -> Bytes {
  @network.dns_record(
    6,
    @lab.join_bytes([
      b"\x02ns\x07example\x00\x0ahostmaster\x07example\x00",
      long(1),
      long(60),
      long(60),
      long(600),
      long(2),
    ]),
    ttl~,
  )
}

///|
async fn Upstream::answer(
  self : Upstream,
  record~ : Bytes = b"",
  authority~ : Bytes = b"",
  extra~ : Bytes = b"",
  code~ : Int32 = 0,
  tc~ : Bool = false,
) -> Unit {
  (self.send)(
    @network.dns_answer(self.query, record~, authority~, extra~, code~, tc~),
  )
}

///|
struct DnsLab {
  first : Resolver
  second : Resolver
  vm : @lab.Machine
  udp : @socket.UdpClient
  tcp : @socket.Tcp
  mut seq : Int32
}

///|
fn DnsLab::query(
  self : DnsLab,
  name : String,
  kind~ : Int32 = 1,
  extra~ : Bytes = b"",
) -> Bytes {
  self.seq += 1
  let q = @network.question(self.seq, name, kind~)
  if extra.is_empty() {
    q
  } else {
    @lab.join_bytes([q[:10].to_owned(), b"\x00\x01", q[12:].to_owned(), extra])
  }
}

///|
async fn DnsLab::replace(self : DnsLab, next : Resolver) -> Unit {
  self.vm.child.stdin.write(
    @utf8.encode("resolver " + next.tcp.local_addr().port.to_string() + "\n"),
  )
  assert_eq(self.vm.child.stdout.text.read_line(), Some("changed"))
}

///|
async fn DnsLab::send(self : DnsLab, q : Bytes, tcp~ : Bool = false) -> Unit {
  if tcp {
    self.tcp.write(framed(q))
  } else {
    self.udp.send(q)
  }
}

///|
async fn DnsLab::expect(
  self : DnsLab,
  q : Bytes,
  tcp~ : Bool = false,
  record~ : Bytes = b"",
  authority~ : Bytes = b"",
  extra~ : Bytes = b"",
  code~ : Int32 = 0,
  tc~ : Bool = false,
  cached~ : Bool = false,
) -> Unit {
  if cached {
    self.send(q, tcp~)
  }
  let actual = @async.with_timeout(3000, () => {
    if tcp {
      dns_read(self.tcp)
    } else {
      self.udp.recv()
    }
  })
  let expected = @network.dns_answer(q, record~, authority~, extra~, code~, tc~)
  assert_eq(@lab.u16(actual, 2) & 0xfb7f, @lab.u16(expected, 2) & 0xfb7f)
  assert_eq(@lab.u16(actual, 0), @lab.u16(q, 0))
  assert_eq(actual[4:].to_owned(), expected[4:].to_owned())
  if cached {
    assert_true(self.first.pending.is_empty() && self.second.pending.is_empty())
  }
}

///|
async fn dns_fixture(timeout : Int32, run : async (DnsLab) -> Unit) -> Unit {
  let executable = @env.get_env_var("OPENLEPUS_DNS_FIXTURE").unwrap_or(
    @lab.artifact(
      "native/debug/build/openlepus/network/dnsfixture/dnsfixture.exe",
    ),
  )
  @async.with_timeout(timeout, () => {
    let first = endpoints()
    defer first.close()
    let second = endpoints()
    defer second.close()
    @async.with_task_group(group => {
      first.listen(group)
      second.listen(group)
      let vm = @lab.launch(group, executable, [
        first.tcp.local_addr().port.to_string(),
      ])
      errdefer @async.protect_from_cancel(() => vm.stop())
      guard vm.child.stdout.text.read_line() is Some(line) &&
        line.has_prefix("ready ") else {
        fail("DNS fixture did not report its bound port")
      }
      let port = @string.parse_int(line[6:])
      guard port is (1024..<=65535) else { fail("invalid DNS fixture port") }
      let addr = @socket.Addr::parse("127.0.0.1:\{port}")
      let tcp = @socket.Tcp::connect(addr)
      defer tcp.close()
      let udp = @socket.UdpClient(addr)
      defer udp.close()
      run({ first, second, vm, tcp, udp, seq: 0, })
      vm.child.stdin.close()
      assert_eq(vm.finish(), 0)
      assert_true(vm.child.stdout.text.read_line() is None)
    })
  })
}

///|
async fn DnsLab::ping(self : DnsLab) -> Unit {
  self.vm.child.stdin.write(b"ping\n")
  assert_eq(self.vm.child.stdout.text.read_line(), Some("pong"))
}

///|
async test "DNS loop stalls delay both control and local answers without losing the listener" {
  dns_fixture(12000, d => {
    let worker = d.vm.child
    let record = @network.dns_record(16, b"\x05wired", ttl=0)
    for fault in ["block", "spin"] {
      d.ping()
      d.expect(d.query("ready.openlepus.test", kind=16), record~, cached=true)
      let gate = @fs.tmpdir(prefix="openlepus-dns-stall-")
      defer @fs.remove(gate, allow_missing=true)
      worker.stdin.write(@utf8.encode(fault + " " + gate + "\n"))
      assert_eq(worker.stdout.text.read_line(), Some("stalling"))
      let start = @async.now()
      let q = d.query("ready.openlepus.test", kind=16)
      d.send(q)
      @async.with_task_group(group => {
        worker.stdin.write(b"ping\n")
        let mut progress = false
        let ping = group.spawn(() => {
          assert_eq(worker.stdout.text.read_line(), Some("pong"))
          progress = true
        })
        assert_true(@async.with_timeout_opt(500, () => d.udp.recv()) is None)
        assert_false(progress)
        let detection = @async.now() - start
        @fs.remove(gate)
        ping.wait()
        // Consume the late datagram separately. Only new transactions
        // can establish that the listener continues to serve clients.
        d.expect(q, record~)
        for _ in 0..<2 {
          d.expect(
            d.query("ready.openlepus.test", kind=16),
            record~,
            cached=true,
          )
        }
        assert_true(worker.try_wait() is None)
        println(
          "DNS \{fault} first miss ms=\{detection} verified ms=\{@async.now()-start}",
        )
      })
    }
  })
}

///|
async test "resolver replacement closes silent exchanges without another query" {
  dns_fixture(10000, d => {
    for
      (current, next) in [
        (d.first, d.second),
        (d.second, d.first),
        (d.first, d.first),
      ] {
      let q = d.query("quiet.example")
      d.send(q, tcp=true)
      ignore(current.take(q, tcp=true))
      d.replace(next)
      @async.with_timeout(500, () => {
        while current.connected > 0 {
          @async.sleep(1)
        }
      })
      let cached = d.query("origin.test")
      d.send(cached, tcp=true)
      d.expect(cached, tcp=true, record=ipv4(1, ttl=0))
    }
  })
}

///|
async test "Linux DNS forwarding between isolated loopback peers" {
  dns_fixture(30000, d => {
    let upstream = d.first
    let private_type = 65280
    // Scheduling can cross a whole second even on an immediate cache hit.
    // Check the full wire answer here and exact TTL boundaries in the model.
    async fn cached_a(name : String, octet : Int32, max_ttl : Int32) -> Unit {
      let hit = d.query(name)
      d.send(hit)
      let packet = @async.with_timeout(3000, () => d.udp.recv())
      let ttl = @lab.u16(packet, hit.length() + 8)
      assert_true(ttl > 0 && ttl <= max_ttl)
      assert_eq(packet, @network.dns_answer(hit, record=ipv4(octet, ttl~)))
      assert_true(d.first.pending.is_empty() && d.second.pending.is_empty())
    }
    async fn ready() {
      d.expect(
        d.query("ready.openlepus.test", kind=16),
        record=@network.dns_record(16, b"\x05wired", ttl=0),
        cached=true,
      )
    }
    ready()
    d.expect(d.query("origin.test"), record=ipv4(1, ttl=0), cached=true)
    d.expect(d.query("ready.openlepus.test"), cached=true)
    d.expect(d.query("test"), cached=true)
    d.expect(d.query("openlepus.test", kind=28), cached=true)
    d.expect(d.query("absent.TeSt"), code=3, cached=true)
    let q = d.query("ready.openlepus.test", kind=16)
    let two = @lab.join_bytes([
      q[:4].to_owned(),
      @lab.word(2),
      q[6:].to_owned(),
      d.query("origin.test")[12:].to_owned(),
    ])
    d.send(two)
    let error = d.udp.recv()
    assert_eq(@lab.u16(error, 0), @lab.u16(q, 0))
    assert_eq(@lab.u16(error, 2) & 0x800f, 0x8001)
    d.expect(
      d.query("version.example", extra=@network.dns_opt(1232, version=1)),
      extra=@network.dns_opt(1232, code=1),
      cached=true,
    )
    // Hold A until AAAA completes to detect a serialized resolver.
    for code in [0, 5] {
      let name = if code == 0 { "v4.example" } else { "refused.example" }
      let a = d.query(name)
      let aaaa = d.query(name, kind=28)
      d.send(a)
      d.send(aaaa)
      let v4 = upstream.take(a)
      let v6 = upstream.take(aaaa)
      let authority = if code == 0 { soa(2) } else { b"" }
      v6.answer(code~, authority=if code == 0 { soa(30) } else { b"" })
      d.expect(aaaa, code~, authority~)
      v4.answer(record=ipv4(10))
      d.expect(a, record=ipv4(10))
      d.expect(d.query(name, kind=28), code~, authority~, cached=true)
      d.expect(d.query(name.to_upper()), record=ipv4(10), cached=true)
    }
    let direct = d.query("direct.example")
    d.tcp.write(framed(direct)[:1])
    let slow = d.query("slow.example")
    d.send(slow)
    let release = upstream.take(slow)
    ready()
    d.tcp.write(framed(direct)[1:])
    upstream.take(direct, tcp=true).answer(record=ipv4(11))
    d.expect(direct, tcp=true, record=ipv4(11))
    release.answer(record=ipv4(12))
    d.expect(slow, record=ipv4(12))
    let retry = d.query("retry.example")
    d.send(retry)
    upstream.take(retry).answer(tc=true)
    upstream.take(retry, tcp=true).answer(record=ipv4(13))
    d.expect(retry, record=ipv4(13))
    d.expect(d.query("retry.example"), record=ipv4(13), cached=true)
    for
      (kind, data) in [
        (5, b"\x04host\xc0\x12"),
        (private_type, b"\x00\x01\xff\x0c"),
      ] {
      let alias_query = d.query("alias.example", kind~)
      d.send(alias_query)
      let record = @network.dns_record(kind, data)
      upstream.take(alias_query).answer(record~)
      d.expect(alias_query, record~)
      d.expect(d.query("alias.example", kind~), record~, cached=true)
    }
    let large = @network.dns_record(
      16,
      @lab.join_bytes([
        b"\xfa",
        Bytes::make(250, 1),
        b"\xfa",
        Bytes::make(250, 2),
      ]),
    )
    for size in [128, 4096] {
      let name = "size" + size.to_string() + ".example"
      let query = d.query(name, kind=16, extra=@network.dns_opt(size))
      let clamped = d.query(
        name,
        kind=16,
        extra=@network.dns_opt(if size == 128 { 512 } else { 1232 }),
      )
      d.send(query)
      let mut pending = upstream.take(clamped)
      if size == 128 {
        pending.answer(tc=true)
        pending = upstream.take(clamped, tcp=true)
      }
      pending.answer(record=large, extra=@network.dns_opt(4096))
      d.expect(
        query,
        tc=size == 128,
        record=if size == 128 { b"" } else { large },
        extra=@network.dns_opt(1232),
      )
      d.expect(
        d.query(name, kind=16, extra=@network.dns_opt(size)),
        record=large,
        extra=@network.dns_opt(1232),
        tcp=true,
        cached=true,
      )
    }
    let missing = d.query("missing.example")
    d.send(missing)
    upstream.take(missing).answer(code=3, authority=soa(30))
    d.expect(missing, code=3, authority=soa(2))
    d.expect(
      d.query("missing.example", kind=28),
      code=3,
      authority=soa(2),
      cached=true,
    )
    d.expect(
      d.query("MiSSing.example", kind=28),
      code=3,
      authority=soa(2),
      tcp=true,
      cached=true,
    )
    for n in [20, 21] {
      let zero = d.query("volatile.example")
      d.send(zero)
      upstream.take(zero).answer(record=ipv4(n, ttl=0))
      d.expect(zero, record=ipv4(n, ttl=0))
    }
    let silent = d.query("silent.example")
    let stalled = d.query("silent.example", kind=private_type)
    d.send(silent)
    d.send(stalled, tcp=true)
    ignore(upstream.take(silent))
    ignore(upstream.take(stalled, tcp=true))
    // Both forwarding handlers are waiting. The loop and local service
    // must still respond independently before the upstream timeout.
    @async.with_timeout(500, () => {
      d.ping()
      ready()
    })
    d.expect(silent, code=2)
    d.expect(stalled, code=2, tcp=true)
    d.expect(d.query("silent.example"), code=2, cached=true)
    d.expect(d.query("silent.example", kind=private_type), code=2, cached=true)
    let txt = d.query("silent.example", kind=16)
    d.send(txt)
    upstream.take(txt).answer(record=@network.dns_record(16, b"\x02ok"))
    d.expect(txt, record=@network.dns_record(16, b"\x02ok"))
    @async.sleep(2100)
    // The negative-cache expiry interval also ages the earlier A record.
    cached_a("v4.example", 10, 59)
    let v6 = @network.dns_record(
      28,
      @lab.join_bytes([b"\x20\x01\x0d\xb8", Bytes::make(11, 0), b"\x01"]),
    )
    for
      (name, kind, record) in [
        ("silent.example", 1, ipv4(21)),
        (
          "silent.example",
          private_type,
          @network.dns_record(private_type, b"\x2a"),
        ),
        ("missing.example", 1, ipv4(21)),
        ("v4.example", 28, v6),
        ("refused.example", 28, v6),
      ] {
      let query = d.query(name, kind~)
      d.send(query)
      upstream.take(query).answer(record~)
      d.expect(query, record~)
    }
    // The fixture admits 32 concurrent requests. Check all 33 IDs.
    let batch = []
    for i in 0..<33 {
      let name = "pending" + i.to_string() + ".example"
      let query = d.query(name)
      batch.push((name, query))
      d.send(query)
    }
    let busy = d.udp.recv()
    let mut rejected = 0
    let mut pending = ""
    let mut late = None
    for (name, packet) in batch {
      if @lab.u16(packet, 0) == @lab.u16(busy, 0) {
        assert_eq(busy, @network.dns_answer(packet, code=2))
        rejected += 1
      } else {
        let request = upstream.take(packet)
        if late is None {
          late = Some(request)
          pending = name
        }
      }
    }
    assert_eq(rejected, 1)
    ready()
    d.expect(d.query("silent.example"), record=ipv4(21), cached=true)
    d.replace(d.second)
    late.unwrap().answer(record=ipv4(30))
    for name in [pending, "silent.example"] {
      let query = d.query(name)
      d.send(query)
      d.second.take(query).answer(record=ipv4(31))
      d.expect(query, record=ipv4(31))
    }
    cached_a(pending, 31, 60)
    d.replace(upstream)
    let restored = d.query(pending)
    d.send(restored)
    upstream.take(restored).answer(record=ipv4(32))
    d.expect(restored, record=ipv4(32))
    assert_true(upstream.pending.is_empty() && d.second.pending.is_empty())
    assert_true(@async.with_timeout_opt(20, () => d.udp.recv()) is None)
    // An idle connection may already have reached EOF. Only data is unexpected.
    assert_false(
      @async.with_timeout_opt(20, () => d.tcp.peek()) is Some(Some(_)),
    )
  })
}

///|
/// Keep the upstream silent until both controls complete. Match by ID
/// because UDP replies may arrive in a different order from the queries.
async test "local and cached DNS survive repeated saturation and release" {
  dns_fixture(15000, d => {
    for round, count in [1, 32, 40, 40] {
      // Prime over TCP, then hit the same cache from a different UDP client.
      let name = "warm-\{round}.example"
      let warm = d.query(name)
      d.send(warm, tcp=true)
      d.first.take(warm, tcp=true).answer(record=ipv4(9))
      d.expect(warm, tcp=true, record=ipv4(9))
      let requests : Map[Int32, Bytes] = Map([])
      for i in 0..<count {
        let q = d.query("load-\{round}-\{i}.example")
        requests[@lab.u16(q, 0)] = q
        d.send(q)
      }
      let admitted = count.min(32)
      for _ in 0..<(count - admitted) {
        let reply = d.udp.recv()
        let id = @lab.u16(reply, 0)
        guard requests.get(id) is Some(q) else {
          fail("unknown or duplicate rejection")
        }
        assert_eq(reply, @network.dns_answer(q, code=2))
        requests.remove(id)
      }
      let held = []
      for _, q in requests {
        held.push(d.first.take(q))
      }
      assert_eq(held.length(), admitted)
      @async.with_timeout(500, () => {
        d.expect(
          d.query("ready.openlepus.test", kind=16),
          record=@network.dns_record(16, b"\x05wired", ttl=0),
          cached=true,
        )
        d.expect(d.query(name), record=ipv4(9), cached=true)
      })
      for request in held {
        request.answer(record=ipv4(10, ttl=0))
      }
      @async.with_timeout(2000, () => {
        while !requests.is_empty() {
          let reply = d.udp.recv()
          let id = @lab.u16(reply, 0)
          guard requests.get(id) is Some(q) else {
            fail("unknown or duplicate success")
          }
          assert_eq(reply, @network.dns_answer(q, record=ipv4(10, ttl=0)))
          requests.remove(id)
        }
      })
      let post = d.query("post-\{round}.example")
      d.send(post)
      d.first.take(post).answer(record=ipv4(11))
      d.expect(post, record=ipv4(11))
    }
  })
}

///|
async test "two live fixtures own distinct loopback ports on both transports" {
  dns_fixture(10000, first => {
    dns_fixture(10000, second => {
      assert_not_eq(first.tcp.remote_addr().port, second.tcp.remote_addr().port)
      for lab in [first, second] {
        for tcp in [true, false] {
          lab.expect(
            lab.query("origin.test"),
            tcp~,
            record=ipv4(1, ttl=0),
            cached=true,
          )
        }
      }
    })
  })
}
