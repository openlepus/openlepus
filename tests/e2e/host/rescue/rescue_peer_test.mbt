///|
/// Only route numbers cross the client UART. Never reuse a cancelled ID.
priv struct RescuePeer {
  vm : @lab.Console
  mode : String
  address : String
  mut issued : Int32
  active : Map[Int32, @aqueue.Queue[Bytes]]
  resolved : Map[Int32, Bool]
  mut renewal : Int32
  mut automatic : Bool
}

///|
async fn RescuePeer::send(self : RescuePeer, id : Int32, route : Int32) -> Unit {
  assert_true(id > 0 && id <= 31)
  self.vm.send(
    @utf8.decode(
      Bytes::from_array([(64 + id).to_byte(), (64 + route).to_byte()]),
    ),
  )
}

///|
async fn RescuePeer::listen(self : RescuePeer) -> Unit {
  for ;; {
    let line = self.vm.lines.get()
    if !line.has_prefix("wr ") {
      continue
    }
    let named = self.mode.has_prefix("dns")
    match line.split(" ").to_array() {
      ["wr", "resolved", key, "10.0.2.15", "10.0.2.15", ms] => {
        let id = @string.parse_int(key)
        assert_true(
          named && !self.resolved.contains(id) && @string.parse_int(ms) < 2000,
        )
        assert_true(self.active.contains(id) || self.renewal == id)
        self.resolved[id] = true
      }
      ["wr", "renewed", key, ip, ms] => {
        let id = @string.parse_int(key)
        assert_true(
          id > 0 &&
          self.renewal == id &&
          ip == self.address[:] &&
          @string.parse_int(ms) < 2000,
        )
        assert_true(!named || self.resolved.contains(id))
        self.renewal = 0
      }
      ["wr", "automatic", ip, "10.0.2.15", ms] => {
        assert_true(self.mode == "dns-auto" && ip == self.address[:])
        let elapsed = @string.parse_int(ms)
        assert_true(elapsed >= 29000 && elapsed < 40000)
        self.automatic = true
      }
      ["wr", "data", key, hex] => {
        let id = @string.parse_int(key)
        assert_true(!named || self.resolved.contains(id))
        assert_true(hex.length() > 0 && hex.length() <= 2048)
        self.active[id].put(@hex.decode(hex.to_owned()))
      }
      ["wr", "end", key] => {
        let id = @string.parse_int(key)
        self.active[id].put(b"")
        self.active.remove(id)
      }
      _ =>
        fail(
          "unexpected Rescue serial event " +
          line[:line.length().min(100)].to_owned(),
        )
    }
  }
}

///|
async fn with_peer(
  guest : RescueGuest,
  mode : String,
  run : async (RescuePeer, @async.TaskGroup) -> Unit,
) -> Unit {
  let vm = guest.peer(mode)
  defer @async.protect_from_cancel(() => vm.machine.stop())
  @async.with_timeout(45000, () => {
    @lab.observed(group => {
      let address = match vm.until("^wr ").split(" ").to_array() {
        ["wr", "static", "10.0.2.20"] if mode == "static" => "10.0.2.20"
        ["wr", "bound", ip, ms] if mode != "static" => {
          assert_true(
            ip is ("10.0.2.32" | "10.0.2.33" | "10.0.2.34" | "10.0.2.35"),
          )
          assert_true(@string.parse_int(ms) < 2000)
          ip.to_owned()
        }
        _ => fail("missing Rescue client address")
      }
      let peer : RescuePeer = {
        vm,
        mode,
        address,
        issued: 0,
        active: {},
        resolved: {},
        renewal: 0,
        automatic: false,
      }
      group.spawn_bg(no_wait=true, () => peer.listen())
      run(peer, group)
      if mode.has_prefix("dns") {
        assert_false(peer.resolved.is_empty())
      }
    })
  })
}

///|
async fn RescuePeer::stream(
  self : RescuePeer,
  route : Int32,
  receive : async (Bytes) -> Bool,
) -> Unit {
  self.issued += 1
  let id = self.issued
  let queue : @aqueue.Queue[Bytes] = @aqueue.Queue(kind=Blocking(256))
  self.active[id] = queue
  self.send(id, route)
  defer @async.protect_from_cancel(() => {
    if self.active.contains(id) {
      self.send(id, 0)
    }
  })
  for ;; {
    let bytes = queue.get()
    if bytes.is_empty() || !receive(bytes) {
      break
    }
  }
}

///|
async fn RescuePeer::forward(
  self : RescuePeer,
  conn : @socket.Tcp,
  origin : String,
  scan : Bool,
) -> Unit {
  defer conn.close()
  let wire = @buffer.Buffer()
  while conn.read() is Some(block) {
    wire.write_bytesview(block)
    if wire.length() > 8192 {
      return
    }
    if wire.to_bytes().find(b"\r\n\r\n") is Some(_) {
      break
    }
  }
  let header = @utf8.decode_lossy(wire.to_bytes())
  guard header.split_once("\r\n") is Some((line, _)) &&
    line.split(" ").to_array() is [verb, target, "HTTP/1.1"] else {
    return
  }
  let path = if self.mode == "dns" {
    guard target.has_prefix(origin + "/") &&
      header.to_lower().contains("\r\nhost: rescue.test\r\n") else {
      return
    }
    target[origin.length():].to_owned()
  } else {
    target.to_owned()
  }
  let route = if path == "/check" {
    guard verb == "POST" &&
      scan &&
      header.contains("\r\nOrigin: " + origin + "\r\n") else {
      return
    }
    8
  } else {
    guard verb == "GET" &&
      [
        "", "/", "/en", "/mark.webp", "/app.js", "/recovery.js", "/events", "", "",
        "",
      ].search(path)
      is Some(i) &&
      i > 0 else {
      return
    }
    i
  }
  @async.with_task_group(g => {
    g.spawn_bg(no_wait=true, () => {
      ignore(conn.read() catch { _ => None })
      g.return_immediately()
    })
    self.stream(route, bytes => {
      conn.write(bytes) catch {
        _ => return false
      }
      true
    })
  })
}

///|
async fn rescue_page(
  guest : RescueGuest,
  mode : String,
  media : String,
) -> Unit {
  @lab.observed(group => {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    let port = server.local_addr().port.to_string()
    let origin = if mode == "dns" {
      "http://rescue.test"
    } else {
      "http://127.0.0.1:" + port
    }
    let scan = media == "unverified"
    let ready : @aqueue.Queue[Unit] = @aqueue.Queue(kind=Blocking(1))
    let attached : @aqueue.Queue[RescuePeer] = @aqueue.Queue(kind=Blocking(1))
    let mut current : RescuePeer? = None
    @lab.build_probe()
    let browser = group.spawn(() => {
      @lab.run_browser(
        group,
        [
          "run", "routing", "--target", "js", "--deny-warn", "--", "rescue-peer",
          port, "40000",
        ],
        { "OPENLEPUS_MEDIA": media, "OPENLEPUS_PEER": mode },
        (path, cmd) => {
          assert_eq(path, "/routing")
          if cmd == "ready" {
            guard current is None else { fail("duplicate browser readiness") }
            ready.put(())
            current = Some(attached.get())
            return ""
          }
          guard current is Some(peer) else { fail("browser not ready") }
          assert_eq(cmd, "renew")
          assert_true(mode != "static" && peer.renewal == 0)
          peer.issued += 1
          peer.renewal = peer.issued
          peer.send(peer.issued, 7)
          while peer.renewal != 0 {
            @async.sleep(10)
          }
          if scan {
            let bytes = guest.qmp.read(true)
            assert_true(bytes >= 1048576L && bytes < 152043520L)
          }
          ""
        },
      )
    })
    ready.get()
    with_peer(guest, mode, (peer, relay) => {
      relay.spawn_bg(no_wait=true, () => {
        for ;; {
          let conn = server.accept()
          relay.spawn_bg(no_wait=true, () => {
            @async.with_timeout(30000, () => peer.forward(conn, origin, scan))
          })
        }
      })
      errdefer println(
        "Rescue relay mode=\{mode} media=\{media} issued=\{peer.issued} active=\{peer.active.length()} renewal=\{peer.renewal}",
      )
      attached.put(peer)
      browser.wait()
    })
  })
}
