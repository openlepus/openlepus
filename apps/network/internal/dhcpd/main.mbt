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
/// The owner supplies a complete list, including an explicit empty list.
/// On a missing or malformed handoff never serve an unrestricted pool.
fn reservations(data : String?) -> Array[@dhcp.Reservation] raise {
  guard data is Some(text) && text.length() <= 4096 else {
    fail("missing DHCP reservations")
  }
  let entries : Array[@model.AddressReservation] = @json.from_json(
    @json.parse(text, reject_duplicate_keys=true),
  )
  guard entries.length() <= @model.MAX_RESERVATIONS else {
    fail("too many DHCP reservations")
  }
  let result : Array[@dhcp.Reservation] = []
  for entry in entries {
    guard @model.mac_address(entry.mac) is Some(mac) else {
      fail("invalid reservation MAC")
    }
    result.push({
      chaddr: @hex.decode(mac.replace_all(old=":", new="")),
      address: ipv4(entry.address),
    })
  }
  result
}

///|
/// Keep the exclusive socket and the controller's other services alive.
/// Only a replacement owner may resume allocation from verified storage.
async fn suspended() -> Unit {
  for ;; {
    @async.sleep(60000)
  }
}

///|
/// The radio shares UDP 67. Lock a stable inode across lease file
/// replacements, from before binding until both sockets are closed.
async fn claim(path : String) -> @fs.File {
  let lock = @fs.open(
    path,
    mode=ReadWrite,
    create_mode=OpenOrCreate,
    permission=0o600,
  )
  errdefer lock.close()
  guard lock.try_lock(Exclusive) else { fail("LAN DHCP already owned") }
  lock
}

///|
/// Serialize receive, transition, commit and delivery. At most one reply
/// exists. An interrupted write leaves the previous file, while a lost ACK
/// leaves a committed lease. Neither case can produce two active owners.
pub async fn run(args : Array[String]) -> Unit {
  guard @env.get_env_var("OPENLEPUS_ROLE") == Some("router") &&
    @env.get_env_var("OPENLEPUS_SERVICES") is Some("dhcp" | "native") &&
    @env.get_env_var("OPENLEPUS_SLOT") is None &&
    @fs.realpath("/proc/1/exe") == "/init" else {
    fail("expected isolated router")
  }
  let (dev, pool) = config(args)
  let counts = if @env.get_env_var("OPENLEPUS_STATION") == Some("verify") &&
    @env.get_env_var("OPENLEPUS_DHCP_COUNTS") == Some("verify") {
    Some(observation())
  } else {
    None
  }
  let fixed = reservations(@env.get_env_var("OPENLEPUS_RESERVATIONS"))
  guard @env.get_env_var("OPENLEPUS_LAN") == Some(dev) else {
    fail("unexpected LAN")
  }
  let lock = claim("/run/dhcp.lock")
  defer lock.close()
  let socket = @socket.UdpServer(
    @socket.Addr::parse("0.0.0.0:67"),
    reuse_port_lb=true,
  )
  defer socket.close()
  let link = lan_link(socket.fd(), dev)
  let fd = output()
  guard fd >= 0 else { fail("cannot open LAN output") }
  defer ignore(close(fd))
  let mounted = Some(state_volume()) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
  defer (if mounted is Some((_, handle)) { ignore(close(handle)) })
  let start = seconds()
  // The handshake confirms exclusive socket ownership. Disk recovery can
  // exceed the process launch deadline. Block admission and allocation
  // until a verified snapshot replaces this sentinel.
  Recovery::Loading.publish("/run", start)
  replace("/run/dhcp.pid", getpid().to_string())
  @stdio.stdout.write(b"1")
  let storage = match mounted {
    Some((volume, _)) => volume.recover(pool, start, reservations=fixed)
    None => Recovery::Invalid
  }
  storage.publish("/run", start)
  if !(storage is Ready(_)) && counts is Some(trace) {
    report(trace.sample(unavailable=1))
  }
  if storage is ReadOnly(observer) {
    while observe_expiry(observer, "/run", seconds()) is Some(delay) {
      @async.sleep(delay)
    }
    observer.stop()
  }
  guard storage is Ready(engine) && mounted is Some((volume, _)) else {
    return suspended()
  }
  defer engine.stop()
  let mut state = engine.snapshot().unwrap()
  for ;; {
    let input = @async.with_timeout_opt(1000, () => socket.recv(max_len=1473)) catch {
      err if @async.is_being_cancelled() => raise err
      err => {
        if counts is Some(trace) {
          report(trace.sample(recv_error=1))
        }
        raise err
      }
    }
    if counts is Some(trace) {
      if input is Some(_) {
        trace.received = (trace.received + 1).min(65535)
      } else {
        report(trace.sample())
      }
    }
    let now = seconds()
    let expired = engine.tick(now)
    let request = match input {
      Some((data, peer)) if peer.port == 68 => @dhcp.parse(data)
      _ => None
    }
    if !expired && request is None {
      continue
    }
    let reply = request.bind(req => engine.prepare(now, req))
    guard engine.snapshot() is Some(next) else { break }
    if !volume.checkpoint("/run", state, next, now) {
      engine.stop()
      if counts is Some(trace) {
        report(trace.sample(unavailable=1))
      }
      return suspended()
    }
    state = next
    if request is Some(req) && reply is Some(pending) {
      let result = reply_once(
        pending,
        req,
        pool.network,
        link,
        seconds,
        @async.is_being_cancelled,
        (peer, data) => deliver(fd, peer, data),
      )
      if counts is Some(trace) {
        trace.record(result)
      }
    }
    @async.pause()
  }
}
