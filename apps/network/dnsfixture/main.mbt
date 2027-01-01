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
#borrow(path)
extern "C" fn access(path : Bytes, mode : Int32) -> Int32 = "access"

///|
#borrow(data)
extern "C" fn write_pipe(fd : Int32, data : Bytes, size : Int64) -> Int64 = "write"

///|
/// The observer owns an empty directory for the duration of its probe.
/// A synchronous check keeps both the command and DNS loops stalled.
/// If the observer disappears, fail instead of claiming a successful resume.
fn stall_loop(busy : Bool, gate : StringView) -> Unit raise {
  let path = @utf8.encode(gate.to_owned()) + b"\x00"
  // An async stdout write can yield after the client receives the line,
  // allowing the DNS loop to answer before the stall begins.
  let notice = b"stalling\n"
  let size = notice.length().to_int64()
  guard write_pipe(1, notice, size) == size else {
    fail("stall notification failed")
  }
  let start = @monotonic.now_ms()
  let end = start + 6000L
  while @monotonic.now_ms() - start < 1500L || access(path, 0) == 0 {
    let now = @monotonic.now_ms()
    guard now < end else { fail("DNS stall was not released") }
    if busy {
      while @monotonic.now_ms() - now < 5L {
        ()
      }
    } else {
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
        if line.split_once(" ") is Some((fault, gate)) &&
          fault is ("spin" | "block") &&
          !gate.is_empty() {
          stall_loop(fault == "spin", gate)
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
