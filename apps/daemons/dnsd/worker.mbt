///|
priv struct Config {
  pidfile : String
  listen : @socket.Addr
  records : Array[@dns.Record]
  source : @service.Resolver
  wan : String
}

///|
fn endpoint(value : StringView) -> @socket.Addr raise {
  @runtime.endpoint(value, 53)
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
  virt~ : Bool = false,
) -> Config raise {
  guard args is [_, pid, dev, address, profile, source, wan] &&
    lan == Some(dev) &&
    profile is ("lab" | "board") else {
    fail("invalid DNS worker")
  }
  let (pidfile, marker) = match (pid, dev, wan) {
    ("--pid-file=/run/dns.pid", _, _) if @ports.dns_worker(
        wan,
        dev,
        profile,
        uplink,
        virt~,
      ) => ("/run/dns.pid", b"wired")
    ("--pid-file=/run/wlan.pid", "wlan0", "-") if !@ports.r3_uplink(uplink) &&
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
fn Config::lease(
  self : Config,
  frame : Bytes,
  generation : UInt64,
) -> (String?, String?) raise {
  guard self.source == FromLease else { fail("unexpected resolver source") }
  let pair = @router.Resolvers::decode(frame, generation)
  fn peer(ip : String?) -> String? raise {
    if ip is Some(ip) {
      Some(upstream(ip, self.listen))
    } else {
      None
    }
  }
  (peer(pair.primary), peer(pair.alternate))
}

///|
/// Read back the forwarding core, including its own cache generation.
fn installed(server : @server.Server) -> Bytes raise {
  fn host(peer : String?) -> String? raise {
    guard peer is Some(peer) else { return None }
    guard peer.split_once(":") is Some((ip, "53")) else {
      fail("invalid DNS endpoint")
    }
    Some(ip.to_owned())
  }
  let (primary, alternate) = server.upstreams()
  let pair : @router.Resolvers = {
    primary: host(primary),
    alternate: host(alternate),
  }
  pair.encode(server.stats().generation)
}

///|
/// Lock a stable inode independently of the listener address. Replacing
/// the PID file on readiness cannot release or supersede a live owner.
async fn Config::claim(self : Config) -> @fs.File {
  @runtime.claim(self.pidfile + ".lock", owner="DNS worker")
}

///|
/// The controller holds the input pipe open for exactly this instance.
/// A reload acknowledges a new generation even when the address repeats.
/// The controller checks process identity before acting on a PID file.
pub async fn run(args : Array[String]) -> Unit {
  @runtime.require_provider(Dns)
  let plan = config(
    args,
    @env.get_env_var("OPENLEPUS_LAN"),
    uplink=@env.get_env_var("OPENLEPUS_WAN"),
    virt=@roles.installed_virt(),
  )
  let lock = plan.claim()
  defer lock.close()
  let (initial, alternate) = match plan.source {
    FromLease =>
      plan.lease(@stdio.stdin.read_exactly(@router.RESOLVER_FRAME), 1UL)
    LocalOnly => (None, None)
    Static(ip) => (Some(upstream(ip, plan.listen)), None)
  }
  serve(
    plan.listen,
    plan.records,
    initial,
    alternate?,
    local_only=plan.source is LocalOnly,
    lease_names=!(plan.source is LocalOnly),
    server => {
      @async.with_task_group(group => {
        @runtime.publish_pid(plan.pidfile)
        if @ports.r3_pair(plan.wan, args[2]) &&
          @env.get_env_var("OPENLEPUS_MDNS") == Some("router") {
          group.spawn_bg(no_wait=true, allow_failure=true, () => {
            announce_router(plan.listen, args[2])
          })
        }
        group.spawn_bg(no_wait=true, () => plan.monitor(server))
        @stdio.stdout.write(
          if plan.source == FromLease {
            installed(server)
          } else {
            b"1"
          },
        )
        while @stdio.stdin.peek() is Some(_) {
          let frame = @stdio.stdin.read_exactly(@router.RESOLVER_FRAME)
          let (primary, next) = plan.lease(
            frame,
            server.stats().generation + 1UL,
          )
          server.replace(primary, alternate?=next)
          @stdio.stdout.write(installed(server))
        }
      })
    },
  )
}
