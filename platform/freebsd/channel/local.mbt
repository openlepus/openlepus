///|
/// The manager and HTTPS proxy share a process. Keep the listener bound
/// for its lifetime and authenticate each connection before decoding calls.
#borrow(dst)
extern "C" fn random(dst : FixedArray[Byte]) -> Unit = "bsd_random"

///|
#borrow(a, b)
extern "C" fn equal(a : Bytes, b : Bytes) -> Bool = "bsd_equal"

///|
let active : Ref[(@socket.Addr, Bytes)?] = Ref(None)

///|
pub async fn connect() -> @socket.Tcp {
  guard active.val is Some((addr, key)) else { fail("manager unavailable") }
  let stream = @socket.Tcp::connect(addr)
  errdefer stream.close()
  stream.write(key)
  stream
}

///|
pub async fn serve(handle : async (@socket.Tcp) -> Unit) -> Unit {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let bytes = FixedArray::make(32, b'\x00')
  random(bytes)
  let key = Bytes::from_array(bytes[:])
  active.val = Some((server.local_addr(), key))
  defer {
    active.val = None
  }
  server.run_forever(max_connections=32, allow_failure=true, stream => {
    let received = @async.with_timeout(2000, () => stream.read_exactly(32))
    guard equal(received, key) else { fail("unauthorized channel") }
    handle(stream)
  })
}
