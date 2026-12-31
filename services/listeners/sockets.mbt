///|
using @model {type ListeningSocket, type SocketSnapshot}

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
  Some({
    protocol: protocol + (if ipv6 { "6" } else { "" }),
    address: socket_address(address, ipv6),
    port: number,
  })
}

///|
/// Raises on inaccessible or oversized tables rather than claiming no sockets.
pub async fn listening_sockets() -> SocketSnapshot {
  read_socket_tables(path => @processes.read_text(path, limit=2097152))
}

///|
async fn read_socket_tables(read : async (String) -> String) -> SocketSnapshot {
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
    let text = read(path) catch {
      @os_error.OsError(NotFound, ..) if ipv6 => {
        missing_ipv6 += 1
        continue
      }
      err => raise err
    }
    let lines = text.split("\n").to_array()
    guard lines.length() > 1 &&
      lines[0].contains("local_address") &&
      text.has_suffix("\n") else {
      fail("incomplete socket table")
    }
    for index = 1; index < lines.length(); index = index + 1 {
      let line = lines[index]
      if line.trim().is_empty() {
        continue
      }
      if parse_socket_line(line.to_owned(), protocol, ipv6) is Some(item) {
        guard result.length() < @model.LISTENER_LIMIT else {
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
/// A queue sample is scoped to one unconnected IPv4 socket. A shared
/// endpoint, incomplete table or missing inode provides no evidence.
fn udp_queue(
  text : String,
  address : String,
  port : Int32,
) -> (UInt64, UInt32)? raise {
  let lines = text.split("\n").to_array()
  guard lines.length() > 1 &&
    lines[0].contains("local_address") &&
    lines[0].contains("rx_queue") &&
    text.has_suffix("\n") else {
    return None
  }
  let mut found = None
  for i in 1..<lines.length() {
    let line = lines[i]
    if line.trim().is_empty() {
      continue
    }
    guard parse_socket_line(line.to_owned(), "udp", false) is Some(socket) &&
      socket.address == address &&
      socket.port == port else {
      continue
    }
    let fields = line.split(" ").filter(s => !s.is_empty()).to_array()
    guard found is None &&
      fields.length() >= 10 &&
      fields[4].split_once(":") is Some((_, rx)) &&
      rx.length() == 8 else {
      return None
    }
    let inode = @string.parse_uint64(fields[9], radix=10)
    guard inode > 0UL else { return None }
    found = Some((inode, @string.parse_uint(rx, radix=16)))
  }
  found
}

///|
/// Read only after a local probe has timed out.
pub async fn udp_backlog(address : String, port : Int32) -> (UInt64, UInt32)? {
  udp_queue(@processes.read_text("/proc/net/udp", limit=2097152), address, port)
}
