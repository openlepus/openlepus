///|
async fn Board::arp(self : Board) -> Unit {
  let mac = b"\x02\x00\x00\x00\x00\x17"
  let ip = b"\x0a\x00\x02\x17"
  let server = b"\x0a\x00\x02\x0f"
  let socket = @socket.Tcp::connect(
    @socket.Addr::parse("127.0.0.1:" + self.port),
  )
  defer socket.close()
  socket.write(
    @lab.join_bytes([
      b"\x00\x00\x00\x3c",
      Bytes::make(6, 255),
      mac,
      b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x01",
      mac,
      ip,
      Bytes::make(6, 0),
      server,
      Bytes::make(18, 0),
    ]),
  )
  @async.with_timeout(5000, () => {
    for ;; {
      let header = socket.read_exactly(4)
      let n = @lab.u16(header, 2)
      assert_true(@lab.u16(header, 0) == 0 && n <= 2048)
      let f = socket.read_exactly(n)
      if n >= 42 &&
        @lab.u16(f, 12) == 0x806 &&
        @lab.u16(f, 20) == 2 &&
        f[28:32] == server[:] {
        assert_true(f[:6] == mac[:] && f[32:38] == mac[:] && f[38:42] == ip[:])
        break
      }
    }
  })
}

///|
async fn Board::read_only(self : Board, standalone : Bool) -> Unit {
  let origin = "http://127.0.0.1:" + self.port
  let media = if standalone { "unavailable" } else { "unsupported" }
  let facts = if standalone { ["uboot", "ethernet"] } else { ["uefi", "snp"] }
  async fn get(path : String, status : Int32) -> (@http.ResponseHeader, Bytes) {
    let (head, body) = @async.with_timeout(10000, () => @http.get(origin + path))
    assert_eq(head.code, status, msg=path)
    (head, body.binary())
  }
  async fn denied(path : String) -> Unit {
    let (head, body) = @async.with_timeout(10000, () => {
      @http.post_text(origin + path, "")
    })
    assert_eq(head.code, 405)
    if path is ("/mark.webp" | "/app.js") {
      assert_eq(head.headers.get("allow"), Some("GET"))
      assert_true(body.binary().is_empty())
    }
  }
  for path in ["/", "/en"] {
    let html = @utf8.decode(get(path, 200).1)
    assert_true(html.contains("<h1 data-state=\"" + media + "\""))
    for code in facts {
      assert_true(html.contains("<dd data-state=\"" + code + "\""))
    }
    for tag in ["<button", "<input", "<form"] {
      assert_false(html.contains(tag))
    }
  }
  for path in ["/mark.webp", "/app.js"] {
    let asset = if path == "/app.js" {
      // The HTTP client returns the decoded body. Check the firmware's
      // encoded response budget independently of the script comparison.
      let wire = @lab.load("rescue-app.js.gz")
      assert_true(wire.length() > 2 && wire.length() <= 16000)
      assert_true(wire[:2] == b"\x1f\x8b"[:])
      @lab.load("rescue-diagnostics.js")
    } else {
      let logo = @fs.read_binary(@lab.root + "/apps/dashboard/public" + path)
      assert_true(logo.length() <= 16000)
      logo
    }
    assert_false(asset.is_empty())
    for suffix in ["", "?v=1", "/missing"] {
      let available = suffix != "/missing"
      let (head, data) = get(path + suffix, if available { 200 } else { 404 })
      if available {
        assert_eq(
          head.headers.get("content-type"),
          Some(
            if path == "/mark.webp" {
              "image/webp"
            } else {
              "text/javascript"
            },
          ),
        )
        assert_eq(
          head.headers.get("cache-control"),
          if path == "/mark.webp" {
            None
          } else {
            Some("no-store")
          },
        )
        assert_eq(
          head.headers.get("content-encoding"),
          if path == "/app.js" {
            Some("gzip")
          } else {
            None
          },
        )
        assert_true(asset == data)
      } else {
        assert_true(data.is_empty())
      }
    }
    denied(path)
  }
  @async.with_timeout(10000, () => {
    let (head, stream) = @http.get_stream(origin + "/events")
    defer stream.close()
    assert_eq(head.code, 200)
    let buf = @buffer.Buffer()
    while stream.read() is Some(bytes) {
      buf.write_bytesview(bytes)
      let data = buf.to_bytes()
      assert_true(data.length() <= 192)
      if data.find(b"\n\n") is Some(i) {
        assert_eq(@utf8.decode(data[:i]), "data: " + media + " idle")
        return
      }
    }
    fail("missing Rescue event")
  })
  assert_true(get("/app.js", 200).1 == @lab.load("rescue-diagnostics.js"))
  for path in ["/check", "/en/install", "/repair"] {
    denied(path)
  }
  if standalone {
    self.machine.child.stdin.write(b"\x03")
    ignore(self.expect(["## Application terminated"]))
  }
}

///|
async fn rescue(manual : Bool) -> Unit {
  let target = @env.get_env_var("OPENLEPUS_BPI_R3_TARGET").unwrap_or("rescue")
  guard target is ("rescue" | "tf-local-rescue" | "uboot-rescue") else {
    fail("select a Rescue profile")
  }
  let standalone = target == "uboot-rescue"
  card(
    target,
    dir => {
      let disk = dir + "/sd.img"
      expand_card(dir)
      let first = if manual && target == "tf-local-rescue" {
        Some(cold(dir))
      } else {
        None
      }
      if !manual {
        let offset = 64 * 1048576
        assert_true(region(disk, offset, 4) == b"\xd0\x0d\xfe\xed")
        patch(disk, offset, Bytes::make(4, 0))
      }
      let before = run("sha256sum", [disk])
      if standalone && !manual {
        boot(dir, b => b.arp(), rescue=true, standalone~)
      }
      boot(
        dir,
        b => b.read_only(standalone),
        rescue=true,
        standalone~,
        manual~,
        web=true,
      )
      assert_true(before == run("sha256sum", [disk]))
      if first is Some(identity) {
        assert_true(cold(dir) == identity)
      } else if manual {
        boot(dir, _ => (), web=true)
      }
    },
    deadline=if manual { 180000 } else { 120000 },
  )
}

///|
async test "BPI-R3 automatically serves Web Rescue from the same TF card after a damaged Linux image" {
  rescue(false)
}

///|
async test "BPI-R3 manual Web Rescue leaves a bootable card intact" {
  rescue(true)
}
