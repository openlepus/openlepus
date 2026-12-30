///|
async fn send_query(l : @network.Link, ip : Bytes, q : Bytes) -> Unit {
  @network.udp(
    l.socket,
    @network.client(1),
    l.gateway,
    ip,
    l.scope.server,
    49156,
    53,
    q,
  )
}

///|
async fn dns_exchange(
  l : @network.Link,
  ip : Bytes,
  q : Bytes,
  expected : Bytes,
) -> Unit {
  let start = @async.now()
  send_query(l, ip, q)
  assert_eq(l.receive(1, ip, 53), expected)
  assert_true(@async.now() - start < 2000L)
}

///|
async test "isolated firmware DNS answers only for the recovery link" {
  let base = @lab.sizes("rescue-dhcp")
  let active = @lab.sizes("rescue-dhcp-dns")
  assert_true(active.0 - base.0 <= 49152 && active.1 - base.1 <= 65536)
  @lab.isolated(topology=Exclusive, timeout=60000, (group, dir) => {
    rescue_guest(group, dir, "rescue-dhcp-dns", "", guest => {
      let l = guest.connect()
      defer l.socket.close()
      let ip = l.bind(1, "")
      let record = @network.dns_record(1, l.scope.server, ttl=0)
      for
        (name, kind, code) in [
          ("ReScUe.TeSt", 1, 0),
          ("rescue.test", 28, 0),
          ("rescue.test", 16, 0),
          ("test", 1, 0),
          ("missing.test", 1, 3),
          ("ready.openlepus.test", 16, 3),
          ("outside.example", 1, 5),
        ] {
        let q = @network.question(l.next_id(), name, kind~)
        dns_exchange(
          l,
          ip,
          q,
          @network.dns_answer(
            q,
            record=if name == "ReScUe.TeSt" { record } else { b"" },
            code~,
            aa=code != 5,
            ra=false,
          ),
        )
      }
      fn extended(size : Int32) -> Bytes {
        let q = @network.question(l.next_id(), "rescue.test")
        let prefix = @lab.join_bytes([
          q[:11].to_owned(),
          b"\x01",
          q[12:].to_owned(),
        ])
        if size == 0 {
          return @lab.join_bytes([prefix, @network.dns_opt(1232, version=1)])
        }
        let n = size - q.length() - 15
        @lab.join_bytes([
          prefix,
          @network.dns_opt(1232)[:9].to_owned(),
          @lab.word(n + 4),
          @lab.word(12),
          @lab.word(n),
          Bytes::make(n, 0),
        ])
      }
      let bad = extended(0)
      dns_exchange(
        l,
        ip,
        bad,
        @network.dns_answer(bad, ra=false, extra=@network.dns_opt(1232, code=1)),
      )
      let full = extended(1232)
      assert_eq(full.length(), 1232)
      dns_exchange(
        l,
        ip,
        full,
        @network.dns_answer(
          full,
          record~,
          aa=true,
          ra=false,
          extra=@network.dns_opt(1232),
        ),
      )
      let a = @network.question(l.next_id(), "rescue.test")
      let two = @lab.join_bytes([
        a[:5].to_owned(),
        b"\x02",
        a[6:].to_owned(),
        @network.question(0, "test", kind=28)[12:].to_owned(),
      ])
      dns_exchange(
        l,
        ip,
        two,
        @lab.join_bytes([a[:2].to_owned(), b"\x81\x01", Bytes::make(8, 0)]),
      )
      for q in [extended(1233), Bytes::make(11, 0), @network.dns_answer(a)] {
        send_query(l, ip, q)
      }
      l.quiet()
      let last = @network.question(l.next_id(), "rescue.test")
      dns_exchange(
        l,
        ip,
        last,
        @network.dns_answer(last, record~, aa=true, ra=false),
      )
      assert_true(guest.samples.is_empty())
    })
  })
}

///|
async test "two TCP clients release their slots after a partial frame and idle connection" {
  ignore(@lab.sizes("rescue-dhcp-dns-metrics"))
  @lab.isolated(topology=Exclusive, timeout=60000, (group, dir) => {
    rescue_guest(group, dir, "rescue-dhcp-dns-metrics", "damaged", guest => {
      let peer = guest.peer("dns", probe=true)
      defer @async.protect_from_cancel(() => peer.machine.stop())
      let lease = peer.until("^wr ")
      guard lease.has_prefix("wr bound ") else { fail(lease) }
      assert_eq(peer.until("^wr "), "wr dns transport ready")
      // Keep the peer running until firmware observes both final FINs.
      // Stopping it at the console marker can turn clean closes into idle expiry.
      let end = guest.runtime()
      for
        (key, value) in [
          ("dns_udp", 1L),
          ("dns_tcp", 5L),
          ("dns_full", 1L),
          ("dns_expired", 2L),
          ("dns_peak", 2L),
        ] {
        assert_eq(end[key], value)
      }
      let occupied = guest.samples.filter(s => {
        s["dns_active"] > 0L && s["dns_tcp"] == 3L && s["dns_udp"] == 1L
      })
      assert_eq(end["heap_live"], occupied.last().unwrap()["heap_live"])
    })
  })
}
