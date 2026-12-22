///|
fn post(
  path : String,
  length : Int32,
  cookie : String,
) -> Array[@header.Header] {
  [
    @header.Header::of(":method", "POST"),
    @header.Header::of(":scheme", "https"),
    @header.Header::of(":authority", "device"),
    @header.Header::of(":path", path),
    @header.Header::of("cookie", cookie),
    @header.Header::of("content-length", length.to_string()),
  ]
}

///|
async test "only a clean end releases the last upload byte to the Manager" {
  @async.with_timeout(3000, () => {
    let live : Ref[Int32] = { val: 0, }
    let (sessions, cookie) = test_sessions()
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
          multiplex(io, live, "lan", sessions, () => {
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
        c.headers(1, post("/api/v1/update", 6, cookie))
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
/// Keep admitted streams suspended at the Manager connection boundary.
fn blocked_link(
  live : Ref[Int32],
  sessions : @auth.Sessions,
  opened : () -> Unit,
) -> Link {
  let waiting = @async.Queue(kind=Blocking(1))
  {
    conn: @http2.Conn::new(Server),
    live,
    address: "lan",
    sessions,
    connect: () => {
      opened()
      waiting.get()
    },
    writer: @async.Queue(kind=Blocking(18)),
    observers: 0,
    slots: Map([]),
  }
}

///|
async test "saturation across connections isolates a malformed head and returns every slot" {
  @async.with_timeout(3000, () => {
    let live : Ref[Int32] = { val: 0, }
    let (sessions, cookie) = test_sessions()
    let mut count = 0
    let opened = () => count += 1
    let extra = blocked_link(live, sessions, opened)
    let third = @http2.Conn::new(Client)
    @async.with_task_group(group => {
      for _ in 0..<2 {
        let server = blocked_link(live, sessions, opened)
        let c = @http2.Conn::new(Client)
        for j in 0..<16 {
          c.headers(2 * j + 1, post("/api/v1/config", 2, cookie))
        }
        server.conn.receive(c.take())
        assert_true(server.dispatch(group))
        assert_eq(server.slots.length(), 16)
      }
      assert_eq(live.val, 32)
      // The codec has already closed 1 for a length mismatch. Its
      // Request event must not cause a second reset to escape dispatch.
      third.headers(1, post("/api/v1/config", 2, cookie), end=true)
      third.headers(3, post("/api/v1/config", 2, cookie))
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
    assert_true(count <= 32)
    @async.with_task_group(group => {
      third.headers(5, post("/api/v1/config", 2, cookie))
      extra.conn.receive(third.take())
      assert_true(extra.dispatch(group))
      assert_eq(extra.slots.length(), 1)
    })
    assert_eq(live.val, 0)
  })
}

///|
async test "observation pressure leaves call capacity and reset returns both reservations" {
  @async.with_timeout(3000, () => {
    let live : Ref[Int32] = { val: 0, }
    let (sessions, cookie) = test_sessions()
    let opened = @async.Queue(kind=Blocking(32))
    let links = Array::makei(3, _ => {
      blocked_link(live, sessions, () => {
        ignore(opened.try_put(()) catch { _ => false })
      })
    })
    let clients = [
      @http2.Conn::new(Client),
      @http2.Conn::new(Client),
      @http2.Conn::new(Client),
    ]
    let watch = post("/api/v1/events", 2, cookie)
    watch.push(@header.Header::of("origin", "https://device"))
    watch.push(@header.Header::of("content-type", "application/json"))
    let extra = links[2]
    let third = clients[2]
    @async.with_task_group(group => {
      for i in 0..<2 {
        for j in 0..<10 {
          clients[i].headers(2 * j + 1, watch)
        }
        links[i].conn.receive(clients[i].take())
        assert_true(links[i].dispatch(group))
        for _ in 0..<10 {
          opened.get()
        }
        assert_eq(links[i].observers, 10)
      }
      assert_eq(observers.val, 20)
      third.headers(1, watch)
      extra.conn.receive(third.take())
      assert_true(extra.dispatch(group))
      let ack = extra.writer.get()
      third.receive(extra.conn.take())
      ack.put(())
      let mut status = ""
      while true {
        match third.next() {
          NeedData => break
          Response(stream=1, fields~) => status = fields[0].ascii().1
          _ => ()
        }
      }
      assert_eq(status, "503")
      assert_eq(extra.observers, 0)
      let get = post("/", 0, cookie)
      get[0] = @header.Header::of(":method", "GET")
      third.headers(3, get, end=true)
      extra.conn.receive(third.take())
      assert_true(extra.dispatch(group))
      opened.get()
      assert_eq(extra.observers, 0)
      clients[0].reset(1)
      links[0].conn.receive(clients[0].take())
      assert_true(links[0].dispatch(group))
      while links[0].slots.contains(1) {
        @async.pause()
      }
      assert_eq(links[0].observers, 9)
      assert_eq(observers.val, 19)
      third.headers(5, watch)
      extra.conn.receive(third.take())
      assert_true(extra.dispatch(group))
      opened.get()
      assert_eq(extra.observers, 1)
      assert_eq(observers.val, 20)
    })
    for server in links {
      assert_eq(server.observers, 0)
      assert_eq(server.slots.length(), 0)
    }
    assert_eq(observers.val, 0)
    assert_eq(live.val, 0)
  })
}
