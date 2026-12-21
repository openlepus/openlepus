///|
fn post(path : String, length : Int32) -> Array[@header.Header] {
  [
    @header.Header::of(":method", "POST"),
    @header.Header::of(":scheme", "https"),
    @header.Header::of(":authority", "device"),
    @header.Header::of(":path", path),
    @header.Header::of("authorization", "fixture"),
    @header.Header::of("content-length", length.to_string()),
  ]
}

///|
async test "only a clean end releases the last upload byte to the Manager" {
  @async.with_timeout(3000, () => {
    let live : Ref[Int32] = { val: 0, }
    for ending in ["end", "reset", "trailers", "goaway"] {
      let c = @http2.Conn::new(Client)
      let to_server = @async.Queue(kind=Blocking(2))
      let sent = @async.Queue(kind=Blocking(4))
      let closed = @async.Queue(kind=Blocking(1))
      let io : Peer = {
        read: () => to_server.get(),
        write: bytes => {
          c.receive(bytes)
          while true {
            if c.next() is NeedData {
              break
            }
          }
        },
      }
      let mut calls = 0
      let result = @protocol.Answer::new(202, 0).encode()
      let mut offset = 0
      let mut body = b""
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          multiplex(io, live, "lan", auth => auth == "fixture", () => {
            calls += 1
            {
              read: n => {
                if offset == 0 {
                  sent.get()
                }
                offset += n
                result[offset - n:offset].to_owned()
              },
              write: bytes => {
                if bytes.length() > 6 {
                  assert_eq(@protocol.Call::decode(bytes.to_owned()).length, 6)
                } else {
                  body = body + bytes.to_owned()
                  if body == b"abcde" {
                    to_server.put(Some(c.take()))
                  }
                  if body == b"abcdef" {
                    sent.put(())
                  }
                }
              },
              close: () => ignore(closed.try_put(()) catch { _ => false }),
            }
          })
        })
        c.headers(1, post("/api/v1/update", 6))
        c.data(1, b"abcdef")
        let opening = c.take()
        match ending {
          "end" => c.end(1)
          "reset" => c.reset(1)
          "trailers" =>
            c.headers(1, [@header.Header::of("x-test", "x")], end=true)
          _ => c.goaway()
        }
        to_server.put(Some(opening))
        closed.get()
        to_server.put(None)
      })
      assert_eq(calls, 1)
      assert_eq(body, if ending == "end" { b"abcdef" } else { b"abcde" })
      assert_eq(live.val, 0)
    }
  })
}

///|
async test "saturation across connections isolates a malformed head and returns every slot" {
  @async.with_timeout(3000, () => {
    let live : Ref[Int32] = { val: 0, }
    let waiting = @async.Queue(kind=Blocking(1))
    let mut opened = 0
    fn link() -> Link {
      {
        conn: @http2.Conn::new(Server),
        live,
        address: "lan",
        verify: _ => true,
        connect: () => {
          opened += 1
          waiting.get()
        },
        writer: @async.Queue(kind=Blocking(18)),
        observers: 0,
        slots: Map([]),
      }
    }
    let extra = link()
    let third = @http2.Conn::new(Client)
    @async.with_task_group(group => {
      for _ in 0..<2 {
        let server = link()
        let c = @http2.Conn::new(Client)
        for j in 0..<16 {
          c.headers(2 * j + 1, post("/api/v1/config", 2))
        }
        server.conn.receive(c.take())
        assert_true(server.dispatch(group))
        assert_eq(server.slots.length(), 16)
      }
      assert_eq(live.val, 32)
      // The codec has already closed 1 for a length mismatch. Its
      // Request event must not cause a second reset to escape dispatch.
      third.headers(1, post("/api/v1/config", 2), end=true)
      third.headers(3, post("/api/v1/config", 2))
      third.ping(b"12345678")
      extra.conn.receive(third.take())
      assert_true(extra.dispatch(group))
      assert_eq(extra.slots.length(), 0)
      third.receive(extra.conn.take())
      let events = []
      while true {
        match third.next() {
          NeedData => break
          Reset(stream~, code~, ..) => events.push((stream, code))
          PingAcked(_) => events.push((0, 0))
          _ => ()
        }
      }
      assert_eq(events, [
        (1, @http2.error_protocol_error),
        (3, @http2.error_refused_stream),
        (0, 0),
      ])
    })
    assert_eq(live.val, 0)
    assert_true(opened <= 32)
    @async.with_task_group(group => {
      third.headers(5, post("/api/v1/config", 2))
      extra.conn.receive(third.take())
      assert_true(extra.dispatch(group))
      assert_eq(extra.slots.length(), 1)
    })
    assert_eq(live.val, 0)
  })
}
