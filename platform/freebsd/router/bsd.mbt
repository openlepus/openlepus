///|
fn new_hub(sample : async () -> @model.SystemStatus) -> @feed.Hub {
  @feed.Hub(sample, network=() => reading())
}

///|
extern "C" fn value(i : Int32) -> UInt64 = "bsd_value"

///|
#borrow(dst)
extern "C" fn hostname(dst : FixedArray[Byte], size : UInt64) -> Int32 = "gethostname"

///|
fn sample() -> @model.SystemStatus raise {
  let b = FixedArray::make(256, b'\x00')
  guard hostname(b, b.length().to_uint64()) == 0 else { fail("sysctl") }
  let mut n = 0
  while n < b.length() && b[n] != 0 {
    n += 1
  }
  guard n > 0 && value(1) > 0UL else { fail("sysctl") }
  {
    hostname: @utf8.decode(Bytes::from_array(b[:n])),
    uptime_seconds: value(0),
    memory_total_bytes: value(1),
    memory_available_bytes: (value(2) + value(3)) * value(4),
  }
}

///|
async fn main {
  let role = identity()
  if role == 1 {
    return https()
  }
  if role == 2 {
    return run_router(guest_assets(Router), () => sample())
  }
  guard role == 3 else { fail("role") }
  let last = saved()
  trial.val = Confirmed(last)
  guard last > 0 && commit(last) == 0 else { fail("storage") }
  guard lan_set(last) == 0 else { fail("lan init") }
  controller()
}

///|
async fn https() -> Unit {
  let tls = @transport.Server::new(
    @fs.read_text("/etc/admin.crt"),
    @fs.read_text("/etc/admin.key"),
  )
  let server = @socket.TcpServer(
    @socket.Addr::parse("0.0.0.0:443"),
    reuse_addr=true,
  )
  let lock = @channel.publish("vtnet0")
  defer @channel.unregister(lock)
  guard drop() == 0 else { fail("drop privileges") }
  server.run_forever(max_connections=32, allow_failure=true, socket => {
    let address = socket.local_addr().ip.to_string()
    guard address == ip(lan_read()) else { return }
    tls.serve(socket, trace=false, stream => @proxy.serve(stream, address))
  })
}
