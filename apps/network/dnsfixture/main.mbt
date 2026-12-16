///|
/// The host fixture never accepts an address or a service port.
fn loopback(port : StringView) -> @socket.Addr raise {
  guard port.length() <= 5 else { fail("invalid fixture port") }
  let n = @string.parse_int(port)
  guard n is (1024..<=65535) && n.to_string()[:] == port else {
    fail("invalid fixture port")
  }
  @socket.Addr::parse("127.0.0.1:\{n}")
}

///|
async fn main {
  guard @env.args() is [_, listen_port, upstream_port] else {
    fail("expected listen and upstream ports")
  }
  let listen = loopback(listen_port)
  let upstream = loopback(upstream_port)
  let records = [
    @dns.Record::new("ready.openlepus.test", Txt(b"wired")).unwrap(),
    @dns.Record::new("origin.test", A(0xc0000201U)).unwrap(),
  ]
  @dnsd.serve(listen, records, Some(upstream.to_string()), forwarder => {
    @stdio.stdout.write(b"ready\n")
    while @stdio.stdin.text.read_line() is Some(line) {
      guard line.has_prefix("resolver ") else { fail("expected resolver port") }
      forwarder.replace(Some(loopback(line[9:]).to_string()))
      @stdio.stdout.write(b"changed\n")
    }
  })
}
