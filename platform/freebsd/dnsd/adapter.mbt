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
priv struct LeaseNames {
  version : UInt64
}

///|
fn LeaseNames::new() -> LeaseNames {
  { version: 0UL, }
}

///|
fn LeaseNames::snapshot(self : LeaseNames) -> @dns.LeaseView {
  { version: self.version, index: None, }
}

///|
async fn LeaseNames::watch(_self : LeaseNames, _addr : @socket.Addr) -> Unit {
  for ;; {
    @async.sleep(60000)
  }
}

///|
extern "C" fn subnet() -> Int32 = "subnet"

///|
async fn main {
  serve(
    @socket.Addr::parse("10." + subnet().to_string() + ".0.1:53"),
    [
      @dns.Record::new("wan.openlepus.test", A(0xc6336402U)).unwrap(),
      @dns.Record::new(
        "router.openlepus.test",
        A(0x0a000001U + (subnet().reinterpret_as_uint() << 16)),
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
