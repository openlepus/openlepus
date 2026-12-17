///|
let empty_assets : Assets = {
  html: b"",
  html_en: b"",
  css: b"",
  loader: b"",
  transfer: b"",
  gateway: b"",
  mark: b"",
  icons: b"",
  wasm: b"",
}

///|
async fn frame(ws : @websocket.Conn) -> @model.Frame {
  @model.decode_frame(ws.recv().text.read_all())
}

///|
async test "two local streams isolate topic changes, refresh and disconnect" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let server = listen(0)
      defer server.close()
      let sample : @model.SystemStatus = {
        hostname: "demo",
        uptime_seconds: 42UL,
        memory_total_bytes: 8UL,
        memory_available_bytes: 4UL,
      }
      let mut calls = 0
      group.spawn_bg(no_wait=true) <| () => {
        serve(server, empty_assets, () => {
          calls += 1
          sample
        })
      }
      let address = server.local_addr()
      let url = "ws://\{address}\{@model.WS_PATH}"
      let a = @websocket.connect(url, headers={ "Origin": "http://\{address}" })
      defer a.close()
      let b = @websocket.connect(url)
      defer b.close()
      let host : @model.Values = {
        hostname: Some("demo"),
        uptime_seconds: None,
        network: None,
        maintenance: None,
        memory: None,
      }
      let time : @model.Values = {
        hostname: None,
        uptime_seconds: Some(42UL),
        network: None,
        maintenance: None,
        memory: None,
      }
      a.send_text(@model.Command::Subscribe([Hostname]).encode())
      assert_eq(frame(a), Snapshot(1UL, host))
      b.send_text(@model.Command::Subscribe([Uptime]).encode())
      assert_eq(frame(b), Snapshot(1UL, time))
      // The host has no router journal. This independent reply leaves
      // both readers' selections and state revisions untouched.
      a.send_text(@model.Command::WatchHistory(7UL).encode())
      assert_eq(frame(a), History(7UL, None))
      a.send_text(@model.Command::UnwatchHistory.encode())
      a.send_text(@model.Command::Subscribe([Uptime]).encode())
      assert_eq(
        frame(a),
        Snapshot(2UL, { ..host, uptime_seconds: Some(42UL), }),
      )
      a.send_text(@model.Command::Unsubscribe([Uptime]).encode())
      assert_eq(frame(a), Snapshot(3UL, host))
      a.close()
      b.send_text(@model.Command::Refresh.encode())
      assert_eq(frame(b), Snapshot(2UL, time))
      assert_eq(calls, 1)
      b.send_close()
      @async.sleep(1200)
      assert_eq(calls, 1)
    })
  })
}

///|
async test "invalid handshakes and commands never start collection" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let server = listen(0)
      defer server.close()
      let mut calls = 0
      group.spawn_bg(no_wait=true) <| () => {
        serve(server, empty_assets, () => {
          calls += 1
          raise Failure("unexpected read")
        })
      }
      let url = "ws://\{server.local_addr()}\{@model.WS_PATH}"
      try
        @websocket.connect(url, headers={ "Origin": "http://127.0.0.1:1" })
      catch {
        @websocket.HandshakeRejected(_, res) => assert_eq(res.code, 403)
        err => raise err
      } noraise {
        conn => {
          conn.close()
          fail("different origin accepted")
        }
      }
      for
        expected in [@websocket.PolicyViolation, UnsupportedData, MessageTooBig] {
        let ws = @websocket.connect(url)
        defer ws.close()
        match expected {
          PolicyViolation =>
            ws.send_text("{\"type\":\"subscribe\",\"topics\":[\"unknown\"]}")
          UnsupportedData => ws.send_binary(b"bad")
          _ => {
            ws.start_message(Text)
            ws.write(Bytes::make(4096, b' '))
            ws.flush_partial_data()
            ws.write(b" ")
            ws.end_message()
          }
        }
        try ws.recv() catch {
          @websocket.ConnectionClosed(code, _) => assert_eq(code, expected)
          err => raise err
        } noraise {
          _ => fail("expected a close frame")
        }
      }
      assert_eq(calls, 0)
    })
  })
}
