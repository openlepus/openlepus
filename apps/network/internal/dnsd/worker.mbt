///|
extern "C" fn getpid() -> Int32 = "getpid"

///|
priv struct Config {
  pidfile : String
  listen : @socket.Addr
  records : Array[@dns.Record]
  source : @service.Resolver
  wan : String
}

///|
/// Use canonical unicast addresses. Guest configuration cannot select a
/// loopback or multicast service, choose a port or trigger name resolution.
fn endpoint(value : StringView) -> @socket.Addr raise {
  guard value.length() <= 15 else { fail("invalid IPv4 address") }
  let ip = @socket.IpAddr(value)
  guard ip is Ipv4(raw) &&
    (raw >> 24) is (1..<=223) &&
    raw >> 24 != 127U &&
    ip.to_string()[:] == value else {
    fail("invalid IPv4 address")
  }
  @socket.Addr(ip, 53)
}

///|
fn upstream(value : StringView, listen : @socket.Addr) -> String raise {
  let peer = endpoint(value)
  guard peer != listen else { fail("recursive DNS target") }
  peer.to_string()
}

///|
fn config(
  args : Array[String],
  lan : String?,
  uplink~ : String? = None,
) -> Config raise {
  guard args is [_, pid, dev, address, profile, source, wan] &&
    lan == Some(dev) &&
    profile is ("lab" | "board") else {
    fail("invalid DNS worker")
  }
  let (pidfile, marker) = match (pid, dev, wan) {
    ("--pid-file=/run/dns.pid", _, _) if @ports.dns_worker(
        wan, dev, profile, uplink,
      ) => ("/run/dns.pid", b"wired")
    ("--pid-file=/run/wlan.pid", "wlan0", "-") if uplink != Some("wan") &&
      profile == "lab" &&
      source == "local" &&
      address == "10.43.0.1" => ("/run/wlan.pid", b"wireless")
    _ => fail("unexpected DNS interface")
  }
  let listen = endpoint(address)
  let source : @service.Resolver = match source {
    "local" => LocalOnly
    "lease" => FromLease
    ip => {
      ignore(upstream(ip, listen))
      Static(ip)
    }
  }
  let records = [@dns.Record::new("ready.openlepus.test", Txt(marker)).unwrap()]
  if profile == "lab" {
    records.push(@dns.Record::new("origin.test", A(0xc0000201U)).unwrap())
  }
  { pidfile, listen, records, source, wan, }
}

///|
/// This is the controller's atomic WAN snapshot. An empty file revokes both
/// addresses. Reject a partial pair, mixed interfaces and duplicate targets.
fn Config::lease(self : Config, text : String) -> (String?, String?) raise {
  if text.is_empty() {
    return (None, None)
  }
  let suffix = "@" + self.wan
  fn address(line : StringView) -> String raise {
    let end = line.length() - suffix.length()
    guard end > 7 && line.has_prefix("server=") && line.has_suffix(suffix) else {
      fail("invalid WAN resolver")
    }
    upstream(line[7:end], self.listen)
  }
  match text.split("\n").to_array() {
    [first, ""] => (Some(address(first)), None)
    [first, second, ""] if first != second =>
      (Some(address(first)), Some(address(second)))
    _ => fail("invalid WAN resolver set")
  }
}

///|
async fn Config::snapshot(self : Config, path : String) -> (String?, String?) {
  match self.source {
    LocalOnly => (None, None)
    Static(ip) => (Some(upstream(ip, self.listen)), None)
    FromLease => {
      let file = @fs.open(path, mode=ReadOnly)
      defer file.close()
      let size = file.size()
      // At most two lines of "server=" + fifteen IPv4 characters + "@ethX\n".
      guard file.kind() == Regular && size is (0L..<=56L) else {
        fail("invalid resolver file")
      }
      self.lease(@utf8.decode(file.read_exactly(size.to_int())))
    }
  }
}

///|
const SERVERS = "/run/wan.servers"

///|
/// Lock a stable inode independently of the listener address. Replacing
/// the PID file on readiness cannot release or supersede a live owner.
async fn Config::claim(self : Config) -> @fs.File {
  let lock = @fs.open(
    self.pidfile + ".lock",
    mode=ReadWrite,
    create_mode=OpenOrCreate,
    permission=0o600,
  )
  errdefer lock.close()
  guard lock.try_lock(Exclusive) else { fail("DNS worker already owned") }
  lock
}

///|
async fn Config::publish_pid(self : Config) -> Unit {
  let stage = self.pidfile + ".tmp"
  @fs.write_text(stage, getpid().to_string(), permission=0o600)
  @fs.rename(stage, self.pidfile)
}

///|
/// The controller holds the input pipe open for exactly this instance.
/// A reload acknowledges a new generation even when the address repeats.
/// The controller checks process identity before acting on a PID file.
pub async fn run(args : Array[String]) -> Unit {
  guard @env.get_env_var("OPENLEPUS_ROLE") == Some("router") &&
    @router.prepare_lan_services() is Some("dns" | "native") &&
    @env.get_env_var("OPENLEPUS_SLOT") is None &&
    @fs.realpath("/proc/1/exe") == "/init" else {
    fail("expected isolated router")
  }
  let plan = config(
    args,
    @env.get_env_var("OPENLEPUS_LAN"),
    uplink=@env.get_env_var("OPENLEPUS_WAN"),
  )
  let lock = plan.claim()
  defer lock.close()
  let (initial, alternate) = plan.snapshot(SERVERS)
  serve(
    plan.listen,
    plan.records,
    initial,
    alternate?,
    local_only=plan.source is LocalOnly,
    lease_names=!(plan.source is LocalOnly),
    forwarder => {
      @async.with_task_group(group => {
        plan.publish_pid()
        group.spawn_bg(no_wait=true, () => plan.monitor(forwarder))
        @stdio.stdout.write(b"1")
        while @stdio.stdin.text.read_line() is Some(line) {
          guard plan.source == FromLease else {
            fail("unexpected resolver source")
          }
          guard line == "reload" else { fail("invalid resolver command") }
          let (primary, next) = plan.snapshot(SERVERS)
          forwarder.replace(primary, alternate?=next)
          @stdio.stdout.write(b"1")
        }
      })
    },
  )
}
