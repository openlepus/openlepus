///|
struct Upload {
  socket : @socket.Tcp
  tls : @tls.Tls?
  records : Bytes
  untouched : Bytes
  mut closed : Bool
}

///|
fn Upload::close(self : Upload) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  if self.tls is Some(tls) {
    tls.close()
  }
  self.socket.close()
}

///|
fn prefix(data : Bytes) -> Int32 raise {
  let size = 512 + (u32(data, 260) + 511) / 512 * 512 + u32(data, 264)
  let start = 768 + 32 * ((size + block - 1) / block)
  guard start + 2 * block <= data.length() else {
    fail("short streaming image")
  }
  start
}

///|
async fn Board::update(
  self : Board,
  command : String,
  pending : Ref[Upload?],
  release~ : String = "test-2",
) -> Unit {
  let bundle = @fs.read_binary(
    image(release + (if direct { ".olup" } else { ".olst" })),
  )
  let start = if direct { prefix(bundle) } else { 0 }
  let origin = "https://127.0.0.1:" + self.port
  let ca = image("admin/server.crt")
  async fn reject(offset : Int32) -> Unit {
    let file = self.dir + "/corrupt"
    @fs.write_binary(file, flip(bundle, offset))
    let status = run("curl", [
      "-q",
      "--noproxy",
      "*",
      "--http1.1",
      "-sS",
      "--max-time",
      "60",
      "--cacert",
      ca,
      "-H",
      "Origin: " + origin,
      "-H",
      "Content-Type: application/octet-stream",
      "-H",
      "Expect:",
      "--data-binary",
      "@" + file,
      "-o",
      "/dev/null",
      "-w",
      "%{http_code}",
      origin + "/api/v1/update",
    ])
    assert_true(status == b"422")
  }
  match command {
    "reject-header" => {
      let before = region(self.disk, slot_b, block)
      reject(0)
      assert_true(region(self.disk, slot_b, block) == before)
    }
    "partial" => {
      let socket = @socket.Tcp::connect(
        @socket.Addr::parse("127.0.0.1:" + self.port),
      )
      errdefer socket.close()
      let tls = @tls.Tls::client(
        socket,
        host="127.0.0.1",
        trust=CustomPemFile(ca),
        sni=false,
        require_shutdown=false,
      )
      pending.val = Some({
        socket,
        tls: Some(tls),
        records: region(self.disk, 4096, 1536),
        untouched: region(self.disk, slot_b + block, block),
        closed: false,
      })
      tls.write(
        @utf8.encode(
          "POST /api/v1/update HTTP/1.1\r\nHost: 127.0.0.1:" +
          self.port +
          "\r\nOrigin: " +
          origin +
          "\r\nContent-Type: application/octet-stream\r\nContent-Length: " +
          bundle.length().to_string() +
          "\r\n\r\n",
        ),
      )
      tls.write(bundle[:if direct { start + block + 8192 } else { 8192 }])
      tls.flush_partial_data()
      if direct {
        ignore(
          self.guests
          .get("router")
          .unwrap()
          .until("update: first block durable"),
        )
        assert_true(
          region(self.disk, slot_b, block)[:] == bundle[start:start + block],
        )
      }
    }
    "cut" => {
      let upload = pending.val.unwrap()
      let early = @async.with_timeout_opt(30, () => upload.tls.unwrap().read())
      assert_true(early is None)
      upload.close()
    }
    "reject-block" => {
      let upload = pending.val.unwrap()
      reject(start + block)
      assert_true(region(self.disk, slot_b + block, block) == upload.untouched)
      assert_true(region(self.disk, 4096, 1536) == upload.records)
    }
    _ => fail("unknown firmware operation")
  }
}
