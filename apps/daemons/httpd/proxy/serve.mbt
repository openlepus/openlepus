///|
/// Serve the Linux dashboard on an established TLS stream. The caller owns
/// the stream lifetime and supplies the active LAN address and session table.
pub async fn serve(
  stream : @transport.Stream,
  address : String,
  sessions : @auth.Sessions,
) -> Unit {
  let client : Peer = {
    read: () => stream.read(),
    write: data => stream.write(data),
  }
  if stream.h2() {
    return multiplex(client, active, address, sessions, () => {
      let socket = @channel.connect()
      {
        read: n => socket.read_exactly(n),
        write: bytes => socket.write(bytes),
        close: () => socket.close(),
      }
    })
  }
  exchange(client, address, sessions, trace=stream.trace, () => {
    let socket = @channel.connect()
    (
      { read: () => socket.read(), write: data => socket.write(data), },
      () => socket.close(),
    )
  })
}
