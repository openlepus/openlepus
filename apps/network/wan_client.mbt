///|
/// The controller is the sole writer of network settings. Discovery and
/// renewal run in-process, with no upstream wait in the boot DAG.
priv struct WanSession {
  transport : @dhcpclient.Transport
  machine : @dhcp.ClientMachine
  mut address : UInt32?
  mut next_xid : UInt32
  mut retry_at : Int64
  mut delay : Int64
}

///|
#borrow(bytes)
extern "C" fn wan_getrandom(
  bytes : FixedArray[Byte],
  size : UInt64,
  flags : UInt32,
) -> Int64 = "getrandom"

///|
fn wan_xid() -> UInt32 raise {
  let bytes : FixedArray[Byte] = [0, 0, 0, 0]
  guard wan_getrandom(bytes, 4UL, 1U) == 4L else {
    fail("WAN entropy unavailable")
  }
  (bytes[0].to_uint() << 24) |
  (bytes[1].to_uint() << 16) |
  (bytes[2].to_uint() << 8) |
  bytes[3].to_uint()
}

///|
fn wan_now() -> UInt64 raise {
  @linux.BootTime.milliseconds().reinterpret_as_uint64()
}

///|
/// A DHCP server can repeatedly return a malformed or conflicting plan.
/// Throttle rediscovery independently of the running client's own retries.
priv struct Discovery {
  mut retry_at : Int64
  mut delay : Int64
}

///|
fn Discovery::ready() -> Discovery {
  { retry_at: 0L, delay: 2000L, }
}

///|
fn Discovery::backoff(self : Discovery, now : Int64) -> Unit {
  self.retry_at = now + self.delay
  self.delay = (self.delay * 2L).min(60000L)
}

///|
priv struct WanClient {
  ports : Wired
  mut session : WanSession?
  mut link : @model.Uplink
  mut alternate : String?
  mut ntp : String?
  mut discovery : Discovery
  mut dirty : Bool
}

///|
const WAN_PID = "/run/wan.pid"

///|
fn previous_client(cmdline : String) -> Bool {
  cmdline.split("\u0000").to_array() is [_, "udhcpc", "-f", "-p", pidfile, ..] &&
  pidfile.to_owned() == WAN_PID
}

///|
/// A SIGKILL of the owner bypasses process cancellation. Check the actual
/// command, not a stale PID file, before retiring the previous WAN client.
/// A surviving script only has the old pipe, never the new inbox.
async fn stop_previous_client() -> Unit {
  for entry in @fs.readdir("/proc") {
    guard pid_number(entry[:]) is Some(pid) else { continue }
    let proc = "/proc/" + entry
    let args = @fs.read_text(proc + "/cmdline") catch {
      err if @async.is_being_cancelled() => raise err
      _ => continue
    }
    guard previous_client(args) && @linux.Process::open(pid) is Some(target) else {
      continue
    }
    defer target.close()
    let executable = @fs.realpath(proc + "/exe") catch {
      err if @async.is_being_cancelled() => raise err
      _ => continue
    }
    guard executable == "/bin/busybox" else { continue }
    let current = @fs.read_text(proc + "/cmdline") catch {
      err if @async.is_being_cancelled() || @fs.exists(proc) => raise err
      _ => continue
    }
    if previous_client(current) {
      ignore(target.send(Kill))
    }
  }
}

///|
async fn WanClient::start(self : WanClient) -> Unit {
  let dev = self.ports.wan
  guard @model.mac_address(
      @fs.read_text("/sys/class/net/" + dev + "/address").trim(),
    )
    is Some(mac) else {
    fail("invalid WAN hardware address")
  }
  let bytes = @hex.decode(mac.replace_all(old=":", new=""))
  let machine = @dhcp.ClientMachine::start(bytes, wan_xid(), wan_now()).unwrap()
  let next_xid = wan_xid()
  let transport = @dhcpclient.Transport::open(dev, self.ports.lan, bytes)
  let session : WanSession = {
    transport,
    machine,
    address: None,
    next_xid,
    retry_at: 0L,
    delay: 2000L,
  }
  self.session = Some(session)
  session.send(machine.outbound())
}

///|
fn WanClient::stop(self : WanClient) -> Unit {
  if self.session is Some(session) {
    session.transport.close()
    self.session = None
  }
}

///|
async fn WanSession::send(
  self : WanSession,
  action : @dhcp.ClientAction,
) -> Unit {
  guard action is ClientSend(xid, phase, server) else { return }
  // A blocked send must not extend the server's grant: retain the earlier
  // clock sample, but record it only after the datagram was sent.
  let sent_at = wan_now()
  self.transport.send(xid, phase, server)
  guard self.machine.sent(sent_at) else { fail("WAN DHCP send state") }
  let delay = match phase {
    ClientRenew(_) | ClientRebind(_) => 60000L
    _ => self.delay
  }
  self.retry_at = @async.now() + delay
  self.delay = (delay * 2L).min(60000L)
}

///|
async fn WanClient::activate(
  self : WanClient,
  settings : @model.Settings,
  mode : Activation,
) -> Unit {
  self.stop()
  self.ports.activate(settings, mode)
  self.link = settings.initial_uplink()
  self.alternate = None
  self.ntp = None
  self.dirty = false
  self.discovery = Discovery::ready()
}

///|
async fn Wired::clear_wan(self : Wired) -> Unit {
  busy(["ip", "route", "flush", "dev", self.wan])
  busy(["ip", "addr", "flush", "dev", self.wan])
}

///|
async fn Wired::set_gateway(self : Wired, gateway : String) -> Unit {
  busy(["ip", "route", "replace", "default", "via", gateway, "dev", self.wan])
}

///|
/// The reference provider keeps its original single-server contract.
/// Only a bound wired lease may supply a second endpoint.
fn Listeners::upstreams(
  self : Listeners,
  link : @model.Uplink,
  alternate : String?,
) -> (String?, String?) {
  guard self.subnet == Lan else { return (None, None) }
  if link.state == Bound &&
    link.resolver is Some(_) &&
    self.worker(Dns) is Dnsd(Lan) {
    (link.resolver, alternate)
  } else {
    (link.resolver, None)
  }
}

///|
/// Never cycle a LAN listener on a WAN event. On a partial application the
/// next iteration removes every remaining WAN resource before retrying.
async fn WanClient::install(
  self : WanClient,
  next : @model.Uplink,
  alternate~ : String? = None,
  ntp~ : String? = None,
) -> Unit {
  let change_address = self.dirty || self.link.address != next.address
  let change_route = change_address || self.link.gateway != next.gateway
  self.dirty = true
  if change_address {
    self.ports.clear_wan()
    if next.address is Some(port) {
      address(self.ports.wan, port.cidr())
    }
  }
  if change_route && next.gateway is Some(gateway) {
    self.ports.set_gateway(gateway)
  }
  let servers = self.ports.services.upstreams(next, alternate)
  if change_route || (self.link.resolver, self.alternate) != servers {
    self.ports.set_resolver(servers.0, alternate=servers.1, reload=true)
  }
  if self.ntp != ntp {
    set_ntp(ntp)
  }
  self.dirty = false
  self.link = next
  self.alternate = servers.1
  self.ntp = ntp
}

///|
async fn WanClient::step(self : WanClient, settings : @model.Settings) -> Unit {
  if self.dirty {
    guard @async.now() >= self.discovery.retry_at else { return }
    self.stop()
    self.install(self.link.lost())
  }
  // A transport failure can retire a session while its last valid lease
  // remains installed. Expire that lease even during fresh discovery.
  let current = self.link.at(@metrics.uptime_seconds())
  if current != self.link {
    self.stop()
    self.install(current)
    self.discovery.backoff(@async.now())
  }
  if self.session is None && @async.now() >= self.discovery.retry_at {
    self.start()
  }
  guard self.session is Some(session) else { return }
  let tick = session.machine.tick(wan_now(), session.next_xid)
  self.native_action(session, settings, tick)
  guard self.session is Some(_) else { return }
  if session.transport.receive(current=session.address) is Some(reply) {
    let action = session.machine.receive(reply, wan_now())
    if reply.kind is Nak && action is ClientWithdraw {
      println("WAN DHCP NAK")
    }
    self.native_action(session, settings, action)
  }
  guard self.session is Some(_) else { return }
  if @async.now() >= session.retry_at {
    session.send(session.machine.outbound())
  }
}

///|
async fn WanClient::native_action(
  self : WanClient,
  session : WanSession,
  settings : @model.Settings,
  action : @dhcp.ClientAction,
) -> Unit {
  match action {
    ClientIdle => ()
    ClientSend(_, phase, _) => {
      if phase is ClientRebind(_) {
        println("WAN DHCP rebinding")
      }
      session.send(action)
    }
    ClientWithdraw => {
      self.stop()
      self.install(self.link.lost())
      self.discovery.backoff(@async.now())
    }
    ClientApply(grant) => {
      let event = native_lease_event(grant)
      let (next, alternate, restart) = lease_transition(
        settings,
        self.link,
        Some(event),
        @metrics.uptime_seconds(),
        self.ports.wireless_subnet(),
        previous=self.alternate,
      )
      if restart || next.state != Bound {
        ignore(session.machine.applied(false, wan_now()))
        self.stop()
        self.install(self.link.lost())
        self.discovery.backoff(@async.now())
        return
      }
      let next_xid = wan_xid()
      let ntp = lease_ntp(Some(event), next, self.ntp)
      self.install(next, alternate~, ntp~)
      if session.machine.applied(true, wan_now()) is ClientWithdraw {
        self.stop()
        self.install(self.link.lost())
        self.discovery.backoff(@async.now())
        return
      }
      session.address = Some(grant.address)
      session.next_xid = next_xid
      session.delay = 2000L
      self.discovery = Discovery::ready()
    }
  }
}

///|
/// Do not propagate a DHCP or route failure to the management owner.
async fn WanClient::poll(self : WanClient, settings : @model.Settings) -> Bool {
  guard settings.wan_mode == Dhcp else { return false }
  let previous = self.link
  let cleaning = self.dirty
  @async.with_timeout(1500, () => self.step(settings)) catch {
    err if @async.is_being_cancelled() => raise err
    _ => {
      self.stop()
      if self.dirty {
        self.link = self.link.lost()
        self.alternate = None
      }
      // Clean up a partial installation on the next tick. If cleanup itself
      // fails, retry at a limited rate without holding up the LAN.
      if !self.dirty || cleaning {
        self.discovery.backoff(@async.now())
      }
    }
  }
  self.link != previous
}
