///|
using @dhcp_worker {
  type Authority,
  type Input,
  lan,
  table_changed,
  valid_boot,
  serve,
  observation,
  report,
  reply_once,
}

///|
/// One monotonic clock domain across workers, independent of wall time.
fn seconds() -> UInt64 raise {
  (@linux.BootTime.milliseconds() / 1000L).reinterpret_as_uint64()
}

///|
fn config(
  args : Array[String],
  uplink~ : String? = None,
  virt~ : Bool = false,
) -> (Authority, String, @dhcp.Pool) raise {
  guard args is [_, pid, dev, address, mask, first, last] else {
    fail("invalid LAN worker")
  }
  let owner = match (pid, dev) {
    ("--pid-file=/run/dhcp.pid", _) if @ports.accepts_lan(dev, uplink, virt~) =>
      lan
    ("--pid-file=/run/wlan-dhcp.pid", "wlan0") if !@ports.r3_uplink(uplink) &&
      address == "10.43.0.1" &&
      mask == "255.255.255.0" &&
      first == "10.43.0.20" &&
      last == "10.43.0.80" => radio
    _ => fail("invalid DHCP authority")
  }
  (owner, dev, address_pool(address, mask, first, last))
}

///|
fn address_pool(
  address : String,
  mask : String,
  first : String,
  last : String,
) -> @dhcp.Pool raise {
  let server_id = ipv4(address)
  {
    network: { server_id, mask: ipv4(mask), router: server_id, dns: server_id, },
    first: ipv4(first),
    last: ipv4(last),
    lease_seconds: 3600U,
  }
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
  fixed_addresses(entries)
}

///|
fn fixed_addresses(
  entries : Array[@model.AddressReservation],
) -> Array[@dhcp.Reservation] raise {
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
  @runtime.claim(path, owner="LAN DHCP")
}

///|
/// Serialize transition, commit and delivery. At most one reply
/// exists. An interrupted write leaves the previous file, while a lost ACK
/// leaves a committed lease. Neither case can produce two active owners.
pub async fn run(args : Array[String]) -> Unit {
  @runtime.require_provider(Dhcp)
  let supervisor = @roles.supervised_lan()
  let uplink = @env.get_env_var("OPENLEPUS_WAN")
  let ((owner, dev, pool), fixed) = match supervisor {
    Some(fd) => {
      guard @roles.NativeMessage::receive(fd) is Apply(1L, plan) &&
        @ports.accepts_lan(plan.interface, uplink) else {
        fail("missing supervisor binding")
      }
      let pool = address_pool(plan.address, plan.mask, plan.first, plan.last)
      ((lan, plan.interface, pool), fixed_addresses(plan.reservations))
    }
    None =>
      (
        config(args, uplink~, virt=@roles.installed_virt()),
        reservations(@env.get_env_var("OPENLEPUS_RESERVATIONS")),
      )
  }
  let counts = if owner.scope == Lan &&
    @env.get_env_var("OPENLEPUS_STATION") == Some("verify") &&
    @env.get_env_var("OPENLEPUS_DHCP_COUNTS") == Some("verify") {
    Some(observation())
  } else {
    None
  }
  guard owner.scope == Lan || fixed.is_empty() else {
    fail("unexpected radio reservations")
  }
  guard @env.get_env_var("OPENLEPUS_LAN") == Some(dev) else {
    fail("unexpected LAN")
  }
  let service = "/run/" + owner.service
  let lock = claim(service + ".lock")
  defer lock.close()
  let socket = @socket.UdpServer(
    @socket.Addr::parse("0.0.0.0:67"),
    reuse_port_lb=true,
  )
  defer socket.close()
  let link = lan_link(socket.fd(), dev)
  let fd = output()
  guard fd >= 0 else { fail("cannot open LAN output") }
  defer ignore(@linux.close_fd(fd))
  let mounted = Some(state_volume(owner)) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
  defer (if mounted is Some((_, handle)) { ignore(@linux.close_fd(handle)) })
  let start = seconds()
  // The handshake confirms exclusive socket ownership. Disk recovery can
  // exceed the process launch deadline. Block admission and allocation
  // until a verified snapshot replaces this sentinel.
  Recovery::Loading.publish(owner, "/run", start)
  @runtime.publish_pid(service + ".pid")
  if supervisor is None {
    @stdio.stdout.write(b"1")
  }
  let storage = match mounted {
    Some((volume, _)) => volume.recover(pool, start, reservations=fixed)
    None => Recovery::Invalid
  }
  storage.publish(owner, "/run", start)
  if !(storage is Ready(_)) && counts is Some(trace) {
    report(trace.sample(unavailable=1))
  }
  if storage is ReadOnly(observer) {
    while observe_expiry(owner, observer, "/run", seconds()) is Some(delay) {
      @async.sleep(delay)
    }
    observer.stop()
  }
  guard storage is Ready(engine) && mounted is Some((volume, _)) else {
    return suspended()
  }
  if supervisor is Some(fd) {
    guard @roles.NativeMessage::Observed(1L, @linux.process_id()).send(fd) else {
      fail("DHCP supervisor disconnected")
    }
  }
  async fn receive() -> Input {
    let input = @async.with_timeout_opt(1000, () => socket.recv(max_len=1473)) catch {
      err if @async.is_being_cancelled() => raise err
      err => {
        if counts is Some(trace) {
          report(trace.sample(recv_error=1))
        }
        raise err
      }
    }
    match input {
      Some((data, peer)) if peer.port == 68 => Datagram(@dhcp.parse(data))
      Some(_) => Datagram(None)
      None => Idle
    }
  }
  serve(
    engine,
    receive~,
    counts?,
    clock=seconds,
    probe=check => observe(link, check),
    checkpoint=(previous, next, now) => {
      volume.checkpoint("/run", previous, next, now)
    },
    send=pending => {
      let result = reply_once(
        pending,
        mac => @ethernet.peer(link, mac),
        seconds,
        @async.is_being_cancelled,
        (peer, data) => @ethernet.deliver(fd, peer, data),
      )
      if counts is Some(trace) {
        trace.record(result)
      }
    },
  )
  if counts is Some(trace) {
    report(trace.sample(unavailable=1))
  }
  suspended()
}
