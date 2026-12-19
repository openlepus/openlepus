///|
/// Listening TCP sockets and bound, unconnected UDP sockets in the current
/// network namespace. The snapshot does not identify socket owners.
#derive(Eq, Debug)
pub(all) struct ListeningSocket {
  protocol : String
  address : String
  port : Int32
}

///|
/// A missing IPv6 kernel facility is reported explicitly, not as an empty table.
#derive(Eq, Debug)
pub(all) struct SocketSnapshot {
  sockets : Array[ListeningSocket]
  ipv6_available : Bool
}

///|
#borrow(input, output)
extern "C" fn socket_address(
  input : Bytes,
  ipv6 : Bool,
  output : Bytes,
) -> Int32 = "openlepus_socket_address"

///|
fn parse_socket_line(
  line : String,
  protocol : String,
  ipv6 : Bool,
) -> ListeningSocket? raise {
  let fields = line.split(" ").filter(s => !s.is_empty()).to_array()
  guard fields is [_, endpoint, _, state, ..] else {
    fail("invalid socket table")
  }
  guard state == (if protocol == "tcp" { "0A" } else { "07" }) else {
    return None
  }
  guard endpoint.split_once(":") is Some((address, port)) && port.length() == 4 else {
    fail("invalid socket endpoint")
  }
  let number = @string.parse_int(port, radix=16)
  guard number > 0 && number <= 65535 else { fail("invalid socket port") }
  let output = Bytes::make(64, 0)
  let size = socket_address(
    @utf8.encode(address.to_owned() + "\u0000"),
    ipv6,
    output,
  )
  guard size > 0 && size < 64 else { fail("invalid socket address") }
  Some({
    protocol: protocol + (if ipv6 { "6" } else { "" }),
    address: @utf8.decode(output[:size]),
    port: number,
  })
}

///|
/// Raises on inaccessible or oversized tables rather than claiming no sockets.
pub async fn listening_sockets() -> SocketSnapshot {
  let result = []
  let mut missing_ipv6 = 0
  for
    (path, protocol, ipv6) in [
      ("/proc/net/tcp", "tcp", false),
      ("/proc/net/tcp6", "tcp", true),
      ("/proc/net/udp", "udp", false),
      ("/proc/net/udp6", "udp", true),
    ] {
    // Socket tables include non-listening connections, so their input can be
    // much larger than a single process status even for a small result set.
    let text = proc_text(path, limit=2097152) catch {
      @os_error.OsError(NotFound, ..) if ipv6 => {
        missing_ipv6 += 1
        continue
      }
      err => raise err
    }
    let lines = text.split("\n").to_array()
    for index = 1; index < lines.length(); index = index + 1 {
      let line = lines[index]
      if line.trim().is_empty() {
        continue
      }
      if parse_socket_line(line.to_owned(), protocol, ipv6) is Some(item) {
        guard result.length() < 4096 else {
          fail("socket observation limit exceeded")
        }
        result.push(item)
      }
    }
  }
  guard missing_ipv6 == 0 || missing_ipv6 == 2 else {
    fail("incomplete IPv6 socket tables")
  }
  { sockets: result, ipv6_available: missing_ipv6 == 0, }
}

///|
async fn socket_status() -> Unit {
  let snapshot = listening_sockets()
  if !snapshot.ipv6_available {
    println("IPv6 socket tables unavailable")
  }
  println(table_row(["PROTO", "ADDRESS", "PORT"]))
  for socket in snapshot.sockets {
    println(
      table_row([socket.protocol, socket.address, socket.port.to_string()]),
    )
  }
}
