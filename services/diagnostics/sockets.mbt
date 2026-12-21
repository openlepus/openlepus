///|
pub using @model {type ListeningSocket, type SocketSnapshot}

///|
pub using @listeners {listening_sockets}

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
