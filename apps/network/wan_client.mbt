///|
/// The controller is the sole writer of network settings. Discovery and
/// renewal run in a foreground child, with no upstream wait in the boot DAG.
priv struct WanSession {
  process : @process.Process
  inbox : LeaseInbox
  reader : @async.Task[Unit]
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
  group : @async.TaskGroup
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
fn wan_client_id(mac : String) -> String {
  "01" + mac.replace_all(old=":", new="")
}

///|
fn wan_args(dev : String, script : String) -> Array[String] {
  // Keep BusyBox's MAC-based client ID. Request only the options supported
  // by the single-default-route adapter, never arbitrary DHCP routes.
  [
    "udhcpc",
    "-f",
    "-p",
    WAN_PID,
    "-i",
    dev,
    "-s",
    script,
    "-T",
    "2",
    "-t",
    "3",
    "-A",
    "4",
    "-o",
    "-O",
    "1",
    "-O",
    "3",
    "-O",
    "6",
    "-O",
    "51",
    "-O",
    "42",
  ]
}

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
  let process = @process.spawn(
    self.group,
    "/bin/busybox",
    wan_args(dev, @fs.realpath("/proc/self/exe")),
    extra_env=Map::from_array([
      (WAN_CLIENT_ID, wan_client_id(mac)),
      (WAN_INTERFACE, dev),
    ]),
    stdout=Collect,
    cancel_handler=@process.hard_cancel(),
  )
  self.session = Some(WanSession::new(self.group, process))
}

///|
/// Bind a reader to its own inbox once. No callback consults the current
/// controller session, even when a new instance has the same executable.
fn WanSession::new(
  group : @async.TaskGroup,
  process : @process.Process,
) -> WanSession {
  let inbox : LeaseInbox = { pending: None, }
  let reader = group.spawn(allow_failure=true, () => {
    defer process.stdout.close()
    while process.stdout.text.read_line() is Some(line) {
      inbox.receive(line)
    }
  })
  { process, inbox, reader, }
}

///|
async fn WanClient::stop(self : WanClient) -> Unit {
  if self.session is Some(session) {
    session.reader.cancel()
    session.process.cancel()
    session.process.wait() |> ignore
    self.session = None
  }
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
  if self.session is Some(session) &&
    (
      session.process.try_wait() is Some(_) ||
      ((session.reader.try_wait() is Some(_)) catch { _ => true })
    ) {
    self.stop()
    self.discovery.backoff(@async.now())
  }
  let event = self.session.bind(s => s.inbox.take())
  let ntp = match event {
    Some(Ack(_, ntp~, ..)) => ntp
    _ => None
  }
  let (next, alternate, restart) = lease_transition(
    settings,
    self.link,
    event,
    @metrics.uptime_seconds(),
    self.ports.wireless_subnet(),
    previous=self.alternate,
  )
  if self.link != next || self.alternate != alternate || self.ntp != ntp {
    self.install(next, alternate~, ntp~)
    if next.state == Bound {
      self.discovery = Discovery::ready()
    }
  }
  if restart {
    self.stop()
    self.discovery.backoff(@async.now())
  }
  if self.session is None && @async.now() >= self.discovery.retry_at {
    self.start()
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
