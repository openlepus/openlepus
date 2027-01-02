///|
/// The controller is the sole writer of network settings. Discovery and
/// renewal run in-process, with no upstream wait in the boot DAG.
priv struct WanSession {
  transport : @dhcpclient.Transport
  machine : @dhcp.ClientMachine
  mut address : UInt32?
  mut next_xid : UInt32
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
  mut retry_at : UInt64
  mut delay : UInt64
}

///|
fn Discovery::ready() -> Discovery {
  { retry_at: 0UL, delay: 2000UL, }
}

///|
fn Discovery::backoff(self : Discovery, now : UInt64) -> Unit {
  self.retry_at = now + self.delay
  self.delay = (self.delay * 2UL).min(60000UL)
}

///|
/// Linux counts both edges, including a complete unplug/replug between polls.
/// Keep this per interface, independent of a DHCP session or lease renewal.
priv struct WanCarrier {
  mut next_read : UInt64
  mut changes : String?
  mut down : Bool
}

///|
fn WanCarrier::new() -> WanCarrier {
  { next_read: 0UL, changes: None, down: false, }
}

///|
async fn WanCarrier::changed(
  self : WanCarrier,
  root : String,
  now : UInt64,
) -> Bool {
  guard now >= self.next_read else { return false }
  self.next_read = now + 1000UL
  let changes = @fs.read_text(root + "/carrier_changes")
  guard self.changes != Some(changes) else { return false }
  let down = @fs.read_text(root + "/carrier").trim() == "0"
  let changed = down || self.changes is Some(_)
  self.changes = Some(changes)
  self.down = down
  changed
}

///|
priv struct WanClient {
  carrier : WanCarrier
  ports : Wired
  mut session : WanSession?
  mut plan : WanPlan
  mut discovery : Discovery
  mut dirty : Bool
}

///|
fn wan_identity(
  text : StringView,
  xid : UInt32,
  now : UInt64,
) -> (Bytes, @dhcp.ClientMachine)? {
  guard @model.mac_address(text) is Some(mac) else { return None }
  let bytes = @hex.decode(mac.replace_all(old=":", new="")) catch {
    _ => return None
  }
  @dhcp.ClientMachine::start(bytes, xid, now).map(machine => (bytes, machine))
}

///|
async fn WanClient::start(self : WanClient) -> Unit {
  let dev = self.ports.wan
  let address = @fs.read_text("/sys/class/net/" + dev + "/address")
  guard wan_identity(address.trim(), wan_xid(), wan_now())
    is Some((bytes, machine)) else {
    self.discovery.backoff(wan_now())
    return
  }
  let next_xid = wan_xid()
  let transport = @dhcpclient.Transport::open(
    dev,
    self.ports.lan,
    bytes,
    virt=@roles.installed_virt(),
  )
  let session : WanSession = { transport, machine, address: None, next_xid, }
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
}

///|
async fn WanClient::activate(
  self : WanClient,
  settings : @model.Settings,
  mode : Activation,
  previous~ : @model.Settings? = None,
) -> Unit {
  if previous is Some(current) &&
    current != settings &&
    { ..current, first: settings.first, last: settings.last, } == settings &&
    self.ports.replace_pool(settings, mode) {
    return
  }
  self.stop()
  self.ports.activate(settings, mode)
  self.carrier.next_read = 0UL
  self.plan = WanPlan::initial(settings.initial_uplink())
  self.dirty = false
  self.discovery = Discovery::ready()
}

///|
/// Confirm the mode, never persist a grant. A disconnected uplink is valid
/// only if the previous address and default route have actually gone.
async fn WanClient::trial_ready(self : WanClient, s : @model.Settings) -> Bool {
  let ports = self.ports
  guard s.wan_mode == Dhcp else { return ports.retains(s) }
  guard !self.dirty && s.problem(wireless=ports.wireless_subnet()) is None else {
    return false
  }
  let link = self.plan.link
  let installed = match (link.state, link.address, link.gateway) {
    (Bound, Some(address), Some(gateway)) =>
      @netlink.static_ports_match(
        ports.wan,
        address,
        ports.lan,
        s.port(Lan),
        gateway,
      )
    (Waiting, None, None) | (Expired, None, None) =>
      @netlink.lan_matches(
        ports.wan,
        ports.lan,
        s.port(Lan),
        require_empty_wan=true,
      )
    _ => false
  }
  installed &&
  ports.forwarding_status(s) == Ready &&
  !self.plan.expired(wan_now())
}

///|
async fn Wired::clear_wan(self : Wired) -> Unit {
  @netlink.clear_wan(self.wan)
}

///|
async fn Wired::set_gateway(self : Wired, gateway : String) -> Unit {
  @netlink.set_gateway(self.wan, gateway)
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
  plan : WanPlan,
  ensure_gateway~ : async (Wired, String) -> Unit = Wired::set_gateway,
) -> Unit {
  let next = plan.link
  let change_address = self.dirty || self.plan.link.address != next.address
  let change_route = change_address || self.plan.link.gateway != next.gateway
  let change_ntp = self.dirty || self.plan.ntp != plan.ntp
  // A repeated grant is not evidence that the kernel kept its route.
  // An inconclusive probe alone must not schedule removal of a live address.
  if change_address {
    self.dirty = true
    self.ports.clear_wan()
    if next.address is Some(port) {
      @netlink.configure_ipv4(self.ports.wan, port)
    }
  }
  if next.gateway is Some(gateway) {
    ensure_gateway(self.ports, gateway)
  }
  self.dirty = true
  let servers = self.ports.services.upstreams(next, plan.alternate)
  if change_route || (self.plan.link.resolver, self.plan.alternate) != servers {
    self.ports.set_resolver(servers.0, alternate=servers.1, reload=true)
  }
  self.dirty = false
  self.plan = { ..plan, alternate: servers.1, }
  // A slow or failed clock observer cannot invalidate an installed route.
  if change_ntp {
    self.ports.set_ntp(plan.ntp)
  }
}

///|
async fn WanClient::withdraw(self : WanClient) -> Unit {
  self.stop()
  self.install(self.plan.lost())
  self.discovery.backoff(wan_now())
}

///|
async fn WanClient::step(self : WanClient, settings : @model.Settings) -> Unit {
  if self.dirty {
    guard wan_now() >= self.discovery.retry_at else { return }
    self.stop()
    self.install(self.plan.lost())
  }
  // A transport failure can retire a session while its last valid lease
  // remains installed. Expire that lease even during fresh discovery.
  if self.plan.expired(wan_now()) {
    self.withdraw()
    return
  }
  let changed = self.carrier.changed(
    "/sys/class/net/" + self.ports.wan,
    wan_now(),
  ) catch {
    err if @async.is_being_cancelled() => raise err
    // Preserve the last observation across transient sysfs failures.
    _ => false
  }
  if changed {
    self.stop()
    self.discovery = Discovery::ready()
    if self.plan.link.state == Bound {
      self.install(self.plan.lost())
    }
  }
  guard !self.carrier.down else { return }
  if self.session is None && wan_now() >= self.discovery.retry_at {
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
      if phase is ClientDiscover {
        session.next_xid = wan_xid()
      }
      if phase is ClientRebind(_) {
        println("WAN DHCP rebinding")
      }
      session.send(action)
    }
    ClientWithdraw => self.withdraw()
    ClientApply(grant) => {
      guard WanPlan::from_grant(
          settings,
          grant,
          wan_now(),
          self.ports.wireless_subnet(),
        )
        is Some(plan) else {
        ignore(session.machine.applied(false, wan_now()))
        self.withdraw()
        return
      }
      let next_xid = wan_xid()
      self.install(plan)
      if session.machine.applied(true, wan_now()) is ClientWithdraw {
        self.withdraw()
        return
      }
      session.address = Some(grant.address)
      session.next_xid = next_xid
      self.discovery = Discovery::ready()
    }
  }
}

///|
/// Do not propagate a DHCP or route failure to the management owner.
async fn WanClient::poll(self : WanClient, settings : @model.Settings) -> Bool {
  guard settings.wan_mode == Dhcp else { return false }
  let started = wan_now() catch { _ => return false }
  let previous = self.plan.link
  let cleaning = self.dirty
  @async.with_timeout(1500, () => self.step(settings)) catch {
    err if @async.is_being_cancelled() => raise err
    _ => {
      self.stop()
      if self.dirty {
        self.plan = self.plan.lost()
      }
      // Clean up a partial installation on the next tick. If cleanup itself
      // fails, retry at a limited rate without holding up the LAN.
      if !self.dirty || cleaning {
        self.discovery.backoff(wan_now() catch { _ => started })
      }
    }
  }
  self.plan.link != previous
}
