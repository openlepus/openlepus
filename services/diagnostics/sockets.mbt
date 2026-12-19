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
pub async fn listening_sockets() -> Array[ListeningSocket] {
  let result = []
  for
    (path, protocol, ipv6) in [
      ("/proc/net/tcp", "tcp", false),
      ("/proc/net/tcp6", "tcp", true),
      ("/proc/net/udp", "udp", false),
      ("/proc/net/udp6", "udp", true),
    ] {
    let text = proc_text(path)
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
  result
}

///|
async fn socket_status() -> Unit {
  let sockets = listening_sockets()
  println("PROTO\tADDRESS\tPORT")
  for socket in sockets {
    println("\{socket.protocol}\t\{socket.address}\t\{socket.port}")
  }
}
