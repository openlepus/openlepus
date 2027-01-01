///|
/// The controller starts an observer. Only the isolated fixture supplies
/// the clock writer required to accept the LAN flag.
priv struct Config {
  pidfile : String
  listen : @socket.Addr
  serve : Bool
}

///|
fn endpoint(value : String) -> @socket.Addr raise {
  @runtime.endpoint(value[:], 123)
}

///|
fn config(
  args : Array[String],
  lan : String?,
  wan : String?,
  virt~ : Bool = false,
) -> Config raise {
  guard args is [_, "--pid-file=/run/ntp.pid", address, serve] &&
    lan is Some(dev) &&
    @ports.accepts_lan(dev[:], wan, virt~) &&
    serve is ("lan" | "-") else {
    fail("invalid NTP worker")
  }
  { pidfile: "/run/ntp.pid", listen: endpoint(address), serve: serve == "lan", }
}
