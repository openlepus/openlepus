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
/// Only the host fixture can stop its event loop. Both faults end without
/// requiring the blocked loop to read a second command.
extern "C" fn usleep(us : UInt32) -> Int32 = "usleep"

///|
fn stall_loop(busy : Bool) -> Unit raise {
  let end = @monotonic.now_ms() + 1500L
  while @monotonic.now_ms() < end {
    if !busy {
      ignore(usleep(50000U))
    }
  }
}

///|
const EADDRINUSE = 98

///|
async fn main {
  guard @env.args() is [_, upstream_port] else {
    fail("expected upstream port")
  }
  let listen = @socket.Addr::parse("127.0.0.1:0")
  let upstream = loopback(upstream_port)
  let records = [
    @dns.Record::new("ready.openlepus.test", Txt(b"wired")).unwrap(),
    @dns.Record::new("origin.test", A(0xc0000201U)).unwrap(),
  ]
  // Linux can choose a UDP port already occupied by a TCP listener.
  // Retry only that bind collision before advertising the first endpoint.
  let mut ready = false
  for attempt in 0..<10 {
    @dnsd.serve(listen, records, Some(upstream.to_string()), server => {
      ready = true
      let port = server.local_addr().port
      @stdio.stdout.write(@utf8.encode("ready \{port}\n"))
      while @stdio.stdin.text.read_line() is Some(line) {
        if line is ("spin" | "block") {
          @stdio.stdout.write(b"stalling\n")
          stall_loop(line == "spin")
          continue
        }
        if line == "ping" {
          @stdio.stdout.write(b"pong\n")
          continue
        }
        guard line.has_prefix("resolver ") else {
          fail("expected resolver port")
        }
        server.replace(Some(loopback(line[9:]).to_string()))
        @stdio.stdout.write(b"changed\n")
      }
    }) catch {
      @os_error.OsError(_, raw_code=EADDRINUSE, ..) if !ready && attempt < 9 =>
        continue
      err => raise err
    }
    return
  }
}
