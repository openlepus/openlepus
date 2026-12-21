///|
/// Serve the Linux dashboard on an established TLS stream. The caller owns
/// the stream lifetime and supplies the active LAN address and password file.
pub async fn serve(
  stream : @transport.Stream,
  address : String,
  users : String,
) -> Unit {
  let client : Peer = {
    read: () => stream.read(),
    write: data => stream.write(data),
  }
  if stream.h2() {
    return multiplex(
      client,
      active,
      address,
      authorization => @auth.verify(users, authorization),
      () => {
        let socket = @channel.connect()
        {
          read: n => socket.read_exactly(n),
          write: bytes => socket.write(bytes),
          close: () => socket.close(),
        }
      },
    )
  }
  exchange(
    client,
    address,
    authorization => @auth.verify(users, authorization),
    trace=stream.trace,
    () => {
      let socket = @channel.connect()
      (
        { read: () => socket.read(), write: data => socket.write(data), },
        () => socket.close(),
      )
    },
  )
}
