///|
async test "stream framing handles split reads and rejects oversized lengths" {
  @async.with_timeout(3000, () => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    let writer = @socket.Tcp::connect(listener.local_addr())
    defer writer.close()
    let reader = listener.accept()
    @async.with_task_group(group => {
      defer reader.close()
      group.spawn_bg(() => {
        for part in [b"\x00", b"\x00\x00\x03a", b"bc"] {
          writer.write(part)
          @async.sleep(1)
        }
        frame(writer, b"next")
        writer.write(b"\x00\x01\x00\x00")
      })
      assert_eq(packet(reader), b"abc")
      assert_eq(packet(reader), b"next")
      let rejected = try {
        ignore(packet(reader))
        false
      } catch {
        Failure(_) => true
        err => raise err
      }
      assert_true(rejected)
    })
    assert_true(writer.peek() is None)
  })
}

///|
test "DHCP parser rejects short headers and truncated option values" {
  for
    raw in [
      b"",
      Bytes::make(239, 0),
      @lab.join_bytes([Bytes::make(240, 0), b"\x35\x03\x01\xff"]),
    ] {
    assert_true((Some(@lab.dhcp_options(raw)) catch { _ => None }) is None)
  }
}

///|
test "DNS lookup preserves the request ID and authoritative negative response" {
  let q = question(0x1234, "desk.lan.test")
  assert_eq(
    q, b"\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x04desk\x03lan\x04test\x00\x00\x01\x00\x01",
  )
  let r = answer(q, None)
  assert_true(r[:4] == b"\x12\x34\x85\x83"[:] && r[4:] == q[4:])
}

///|
test "a known IPv4 name has an empty AAAA answer, distinct from NXDOMAIN" {
  let q = question(0x1234, "desk.lan.test", kind=28)
  assert_true(q[q.length() - 5:] == b"\x00\x00\x1c\x00\x01"[:])
  let r = answer(q, None, nodata=true)
  assert_true(r[:4] == b"\x12\x34\x85\x80"[:] && r[4:] == q[4:])
  assert_not_eq(r, answer(q, None))
}
