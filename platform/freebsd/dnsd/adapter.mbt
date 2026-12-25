///|
/// Cache lifetimes, deadlines and observation times share the boot clock.
fn now_ms() -> Int64 raise {
  let ms = millis()
  guard ms >= 0 else { fail("clock") }
  ms
}

///|
extern "C" fn millis() -> Int64 = "millis"

///|
async fn main {
  let network = subnet()
  @server.serve(
    clock=now_ms,
    @socket.Addr::parse("10." + network.to_string() + ".0.1:53"),
    [
      @dns.Record::new("wan.openlepus.test", A(0xc6336402U)).unwrap(),
      @dns.Record::new(
        "router.openlepus.test",
        A(0x0a000001U + (network.reinterpret_as_uint() << 16)),
      ).unwrap(),
    ],
    None,
    _ => {
      println("DNS ready")
      for ;; {
        @async.sleep(60000)
      }
    },
    local_only=true,
  )
}
