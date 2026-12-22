///|
fn new_hub(sample : async () -> @model.SystemStatus) -> @feed.Hub {
  @feed.Hub(sample, network=() => reading())
}

///|
extern "C" fn value(i : Int32) -> UInt64 = "bsd_value"

///|
#borrow(dst)
extern "C" fn hostname(dst : FixedArray[Byte]) -> Int32 = "bsd_name"

///|
fn sample() -> @model.SystemStatus raise {
  let b = FixedArray::make(256, b'\x00')
  let n = hostname(b)
  guard n > 0 && value(1) > 0UL else { fail("sysctl") }
  {
    hostname: @utf8.decode(Bytes::from_array(b[:n])),
    uptime_seconds: value(0),
    memory_total_bytes: value(1),
    memory_available_bytes: value(2),
  }
}

///|
async fn main {
  state.last = saved()
  guard state.last > 0 && commit(state.last) == 0 else { fail("storage") }
  guard lan_set(state.last) == 0 else { fail("lan init") }
  run_router(router_assets(Router), () => sample())
}

///|
async fn https() -> Unit {
  let address = "127.0.0.1"
  let tls = @transport.Server::new(
    @fs.read_text("/etc/admin.crt"),
    @fs.read_text("/etc/admin.key"),
  )
  let users = @fs.read_text("/etc/admin.users")
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:443"),
    reuse_addr=true,
  )
  server.run_forever(max_connections=32, allow_failure=true, socket => {
    tls.serve(socket, trace=false, stream => {
      @proxy.serve(stream, address, users)
    })
  })
}
