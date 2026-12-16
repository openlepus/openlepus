///|
#borrow(fd, name)
extern "C" fn lan_link(fd : @types.Fd, name : Bytes) -> Int32 = "openlepus_dhcp_link"

///|
extern "C" fn claim() -> Int32 = "openlepus_dhcp_claim"

///|
extern "C" fn output() -> Int32 = "openlepus_dhcp_output"

///|
#borrow(mac, data)
extern "C" fn deliver(
  fd : Int32,
  link : Int32,
  server : UInt32,
  dest : UInt32,
  mac : Bytes,
  data : Bytes,
  size : Int32,
) -> Bool = "openlepus_dhcp_deliver"

///|
extern "C" fn ready() -> Bool = "openlepus_dhcp_ready"

///|
extern "C" fn getpid() -> Int32 = "getpid"

///|
extern "C" fn close(fd : Int32) -> Int32 = "close"

///|
#borrow(ts)
extern "C" fn clock_gettime(clock : Int32, ts : FixedArray[Int64]) -> Int32 = "clock_gettime"

///|
/// One monotonic clock domain across workers, independent of wall time.
fn seconds() -> UInt64 raise {
  let ts : FixedArray[Int64] = [0L, 0L]
  // CLOCK_BOOTTIME matches /proc/uptime used at trial admission.
  guard clock_gettime(7, ts) == 0 else { fail("no boot clock") }
  ts[0].reinterpret_as_uint64()
}

///|
fn config(args : Array[String]) -> (String, @dhcp.Pool) raise {
  guard args is [_, "--pid-file=/run/dhcp.pid", dev, address, mask, first, last] &&
    dev is ("eth0" | "eth1") else {
    fail("invalid LAN worker")
  }
  let server_id = ipv4(address)
  let pool : @dhcp.Pool = {
    network: { server_id, mask: ipv4(mask), router: server_id, dns: server_id, },
    first: ipv4(first),
    last: ipv4(last),
    lease_seconds: 3600U,
  }
  (dev, pool)
}

///|
const LEASES = "/run/leases"

///|
/// Serialize receive, transition, commit and delivery. At most one reply
/// exists. An interrupted write leaves the previous file, while a lost ACK
/// leaves a committed lease. Neither case can produce two active owners.
pub async fn run(args : Array[String]) -> Unit {
  guard @env.get_env_var("OPENLEPUS_ROLE") == Some("router") &&
    @env.get_env_var("OPENLEPUS_SERVICES") == Some("dhcp") &&
    @env.get_env_var("OPENLEPUS_SLOT") is None &&
    @fs.realpath("/proc/1/exe") == "/init" else {
    fail("expected isolated router")
  }
  let (dev, pool) = config(args)
  guard @env.get_env_var("OPENLEPUS_LAN") == Some(dev) else {
    fail("unexpected LAN")
  }
  let lock = claim()
  guard lock >= 0 else { fail("LAN DHCP already owned") }
  defer ignore(close(lock))
  let socket = @socket.UdpServer(
    @socket.Addr::parse("0.0.0.0:67"),
    reuse_port_lb=true,
  )
  defer socket.close()
  let link = lan_link(socket.fd(), @utf8.encode(dev + "\u0000"))
  guard link > 0 else { fail("cannot bind LAN") }
  let fd = output()
  guard fd >= 0 else { fail("cannot open LAN output") }
  defer ignore(close(fd))
  let text = read_state(LEASES)
  let start = seconds()
  guard @dhcp.Engine::start(recover(text, start), pool, start) is Some(engine) else {
    fail("invalid LAN pool")
  }
  defer engine.stop()
  let mut state = engine.snapshot().unwrap()
  replace(LEASES, table(state, start, @env.now() / 1000UL))
  replace("/run/dhcp.pid", getpid().to_string())
  guard ready() else { fail("controller unavailable") }
  for ;; {
    let input = @async.with_timeout_opt(1000, () => socket.recv(max_len=1473))
    let now = seconds()
    let expired = engine.tick(now)
    let request = match input {
      Some((data, peer)) if peer.port == 68 => @dhcp.parse(data)
      _ => None
    }
    if !expired && request is None {
      continue
    }
    let reply = match request {
      Some(req) =>
        engine
        .receive(now, req)
        .map(value => @dhcp.encode(pool.network, req, value))
      None => None
    }
    guard engine.snapshot() is Some(next) else { break }
    if state.leases != next.leases || state.conflicts != next.conflicts {
      replace(LEASES, table(next, now, @env.now() / 1000UL))
    }
    state = next
    if reply is Some(packet) &&
      packet.port == 68 &&
      packet.mac.length() == 6 &&
      engine.current() &&
      !@async.is_being_cancelled() {
      // A nonblocking send may drop a packet. The client can retransmit.
      ignore(
        deliver(
          fd,
          link,
          pool.network.server_id,
          packet.address,
          packet.mac,
          packet.payload,
          packet.payload.length(),
        ),
      )
    }
    @async.pause()
  }
}
