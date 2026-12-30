///|
/// Independent wire expectations. The only peer on this link is the EFI
/// application. Require the address learned from its DHCP acknowledgement.
async fn rescue_transport(source : String) -> Unit {
  let target = @socket.Addr::parse("10.0.2.15:53")
  let question = b"\x06rescue\x04test\x00\x00\x01\x00\x01"
  let request = b"\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00" + question
  let answer = b"\x85\x00\x00\x01\x00\x01\x00\x00\x00\x00" +
    question +
    b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x00\x00\x04\x0a\x00\x02\x0f"
  fn frame(packet : Bytes) -> Bytes {
    Bytes::from_array([0, packet.length().to_byte()]) + packet
  }
  async fn session() -> @socket.Tcp {
    let tcp = @socket.Tcp::connect(target)
    errdefer tcp.close()
    guard tcp.local_addr().ip == @socket.IpAddr(source[:]) else {
      fail("unexpected TCP source")
    }
    tcp
  }
  async fn check(tcp : @socket.Tcp, id : Bytes) -> Unit {
    let reply = frame(id + answer)
    guard tcp.read_exactly(reply.length()) == reply else {
      fail("wrong TCP DNS reply")
    }
  }
  let one = @async.with_timeout(2000, session)
  defer one.close()
  let two = @async.with_timeout(2000, session)
  defer two.close()
  @async.with_timeout(2000, () => {
    let first = frame(b"01" + request)
    one.write(first[:1])
    @async.sleep(50)
    one.write(first[1:9])
    @async.sleep(50)
    one.write(first[9:].to_owned() + frame(b"02" + request))
    check(one, b"01")
    check(one, b"02")
    two.write(frame(b"03" + request))
    check(two, b"03")
    // Hold a partial length on one connection. Leave the other idle.
    one.write(b"\x00")
    expect_dns_refusal(session)
    let datagram = @socket.UdpClient(target)
    defer datagram.close()
    datagram.send(b"04" + request)
    guard datagram.recv(max_len=513) == b"04" + answer else {
      fail("UDP unavailable with both TCP peers occupied")
    }
    let (response, _) = @http.get("http://10.0.2.15/")
    guard response.code == 200 else { fail("static diagnostics unavailable") }
  })
  // The firmware must expire both sockets without needing traffic on
  // either of them. Verify the reclaimed slots with new transactions.
  @async.with_timeout(5000, () => {
    expect_dns_close(one)
    expect_dns_close(two)
  })
  @async.with_timeout(2000, () => {
    for prefix in [b"\x00\x00", b"\x04\xd1"] {
      let invalid = session()
      defer invalid.close()
      invalid.write(prefix)
      expect_dns_close(invalid)
    }
    let left = session()
    defer left.close()
    let right = session()
    defer right.close()
    left.write(frame(b"05" + request))
    right.write(frame(b"06" + request))
    check(left, b"05")
    check(right, b"06")
  })
  println("wr dns transport ready")
}

///|
/// The full listener resets the third peer immediately after the handshake.
/// Linux can report ECONNRESET through SO_ERROR before connect returns or
/// through the first read. Only this extra connection may fail to open.
async fn expect_dns_refusal(connect : async () -> @socket.Tcp) -> Unit {
  let extra = connect() catch {
    @os_error.OsError(_, raw_code=104, ..) => return
    err => raise err
  }
  defer extra.close()
  expect_dns_close(extra)
}

///|
/// A peer refused by the firmware can return either FIN or RST.
/// A timeout or an unrelated transport failure must still fail the check.
async fn expect_dns_close(stream : @socket.Tcp) -> Unit {
  let closed = try (stream.read() is None) catch {
    TransportError(@os_error.OsError(_, raw_code=104, ..), ..) => true
    err => raise err
  }
  guard closed else { fail("expected DNS peer to close") }
}
