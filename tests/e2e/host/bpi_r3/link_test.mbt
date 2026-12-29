///|
async fn link(
  b : Board,
  seq~ : Int32 = 0,
  gateway? : Bytes,
  listener? : @socket.TcpServer,
) -> @network.Link {
  let address = match gateway {
    Some(mac) => mac
    None =>
      @hex.decode(
        mac_at(b.dir, "mdio-bus/switch@31/ports/port@1").replace_all(
          old=":",
          new="",
        ),
      )
  }
  @network.Link::new(
    match listener {
      Some(server) => @async.with_timeout(3000, () => server.accept())
      None => @socket.Tcp::connect(@socket.Addr::parse("127.0.0.1:" + b.port))
    },
    address,
    seq~,
  )
}
