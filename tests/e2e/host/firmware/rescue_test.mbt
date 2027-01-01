///|
async fn Board::recover(self : Board, repair : Bool) -> Unit {
  let router = self.guests.get("router").unwrap()
  ignore(router.until("lwIP listening"))
  let bundle = @fs.read_binary(
    image(if repair { "test-2.olup" } else { "factory.olup" }),
  )
  let start = prefix(bundle)
  let target = if repair { slot_b } else { slot_a }
  let before = region(self.disk, 4096, 1024)
  let untouched = region(self.disk, target, block * 2)
  @fs.write_binary(self.dir + "/damaged.olup", flip(bundle, start + block + 42))
  @fs.write_binary(self.dir + "/bad.olst", Bytes::make(2048, 0))
  let mut held : @socket.Tcp? = None
  defer (if held is Some(socket) { socket.close() })
  let addr = @socket.Addr::parse("127.0.0.1:" + self.rescue)
  self.browser(if repair { "recover" } else { "install" }, rescue=true, command => {
    match command {
      "idle" => {
        let socket = @socket.Tcp::connect(addr)
        held = Some(socket)
        socket.write(b"GET /")
      }
      "close" => {
        held.unwrap().close()
        held = None
      }
      "header" | "write" | "other" => {
        let bytes = if command == "other" {
          @fs.read_binary(image("test-2.olup"))
        } else {
          bundle
        }
        let part = bytes[:if command == "other" {
          block + 16384
        } else {
          start + block + 512
        }].to_owned()
        let socket = @socket.Tcp::connect(addr)
        held = Some(socket)
        let path = if repair { "/repair" } else { "/install" }
        let host = "127.0.0.1:" + self.rescue
        socket.write(
          @utf8.encode(
            "POST " +
            path +
            " HTTP/1.1\r\nHost: " +
            host +
            "\r\nOrigin: http://" +
            host +
            "\r\nX-OpenLepus-Confirm: write-and-restart" +
            "\r\nContent-Type: application/octet-stream\r\nContent-Length: " +
            bytes.length().to_string() +
            "\r\n\r\n",
          ),
        )
        socket.write(if command == "header" { flip(part, 0) } else { part })
      }
      "intact" | "first" | "damaged" => {
        assert_true(region(self.disk, 4096, 1024) == before)
        let bytes = region(self.disk, target, 2 * block)
        if command == "intact" {
          assert_true(bytes == untouched)
        } else {
          assert_true(
            bytes[:block] == bundle[start:start + block] &&
            bytes[block:] == untouched[block:],
          )
        }
      }
      _ => fail("unknown recovery operation")
    }
    ""
  })
  let pages = router
    .until("Rescue upload pages bytes ")
    .split("Rescue upload pages bytes ")
    .to_array()
  assert_eq(@string.parse_int(pages[1]), block)
  let heap = router
    .until("Rescue peak heap ")
    .split("Rescue peak heap ")
    .to_array()
  assert_true(@string.parse_int(heap[1]) < 65536)
}

///|
async fn retry(payload : Bool) -> Unit {
  if !enabled(install, "browser installation") {
    return
  }
  board(
    b => {
      let router = b.boot(
        "router",
        fault=if payload { slot_a / 512 } else { 11 },
      )
      ignore(router.until("lwIP listening"))
      b.browser(if payload { "payload" } else { "receipt" }, rescue=true, command => {
        assert_eq(command, "retry")
        let receipt = region(b.disk, 5632, 512)
        if payload {
          assert_true(receipt[:12] == b"OLRC-install"[:])
        } else {
          assert_true(receipt == Bytes::make(512, 0))
        }
        for (pos, len) in [(0, 512), (4096, 1536), (slot_a, block)] {
          assert_true(region(b.disk, pos, len) == Bytes::make(len, 0))
        }
        ""
      })
      ignore(router.until(selected("A", 0)))
      ignore(router.until("init: ready pid=1"))
    },
    blank=true,
  )
}

///|
async test "Web Rescue retries a failed first payload write" {
  retry(true)
}

///|
async test "Web Rescue retries a failed receipt write" {
  retry(false)
}

///|
async test "browser repair keeps identity and saved LAN after slot damage" {
  if enabled(install, "browser installation") {
    board(b => {
      b.seed(false)
      patch(b.disk, slot_a, Bytes::make(512, 0))
      let before = b.identity()
      b.history(true)
      let router = b.boot("router")
      b.recover(true)
      b.updated(1)
      ignore(router.until("persistent data mounted"))
      assert_true(before == b.identity())
      let upstream = b.boot("upstream")
      let client = b.boot("client")
      ignore(client.until("gateway=10.42.7.1 "))
      ignore(client.until("^relay ready$"))
      ignore(upstream.until("upstream ready, WAN management denied"))
      ignore(client.until("^probe source=192.0.2.2$"))
      b.browser("confirm-repair", command => {
        b.confirmation(command)
        ""
      })
      assert_true(before == b.identity())
      router.machine.stop()
      b.history(false)
    })
  }
}
