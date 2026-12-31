///|
priv struct Config {
  pidfile : String
  listen : @socket.Addr
  records : Array[@dns.Record]
  binding : @roles.DnsPlan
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
  guard args.length() == 7 &&
    @roles.DnsPlan::parse(args[1:], uplink, virt~) is Some(binding) &&
    lan == Some(binding.interface) else {
    fail("invalid DNS worker")
  }
  admitted(binding)
}

///|
fn admitted(binding : @roles.DnsPlan) -> Config raise {
  let pidfile = @roles.dns_pidfile(binding.subnet)
  let marker = match binding.subnet {
    Lan => b"wired"
    Radio => b"wireless"
  }
  let listen = endpoint(binding.address)
  if binding.resolver is Static(ip) {
    ignore(upstream(ip, listen))
  }
  let records = [@dns.Record::new("ready.openlepus.test", Txt(marker)).unwrap()]
  if binding.lab {
    records.push(@dns.Record::new("origin.test", A(0xc0000201U)).unwrap())
  }
  { pidfile, listen, records, binding, }
}

///|
fn Config::lease(
  self : Config,
  frame : Bytes,
  generation : UInt64,
) -> (String?, String?) raise {
  guard self.binding.resolver == FromLease else {
    fail("unexpected resolver source")
  }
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
  let supervisor = @roles.supervised_lan()
  let plan = match supervisor {
    Some(fd) => {
      guard @roles.NativeMessage::receive(fd) is Serve(1L, binding) &&
        @env.get_env_var("OPENLEPUS_LAN") == Some(binding.interface) &&
        @env.get_env_var("OPENLEPUS_WAN") == binding.wan else {
        fail("missing DNS binding")
      }
      admitted(binding)
    }
    None =>
      config(
        args,
        @env.get_env_var("OPENLEPUS_LAN"),
        uplink=@env.get_env_var("OPENLEPUS_WAN"),
        virt=@roles.installed_virt(),
      )
  }
  let lock = plan.claim()
  defer lock.close()
  let (initial, alternate) = match plan.binding.resolver {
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
    local_only=plan.binding.resolver is LocalOnly,
    lease_names=!(plan.binding.resolver is LocalOnly),
    server => {
      @async.with_task_group(group => {
        @runtime.publish_pid(plan.pidfile)
        if plan.binding.wan is Some(wan) &&
          @ports.r3_pair(wan, plan.binding.interface) &&
          @env.get_env_var("OPENLEPUS_MDNS") == Some("router") {
          group.spawn_bg(no_wait=true, allow_failure=true, () => {
            announce_router(plan.listen, plan.binding.interface)
          })
        }
        group.spawn_bg(no_wait=true, () => plan.monitor(server))
        if supervisor is Some(fd) {
          return readback(fd, server)
        }
        @stdio.stdout.write(
          if plan.binding.resolver == FromLease {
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

///|
fn descriptor(value : Int32) -> @types.Fd = "%identity"

///|
/// The guest accepts only immutable static forwarding. Every takeover
/// rechecks both upstream slots and the cache generation on this instance.
async fn readback(fd : Int32, server : Server) -> Unit {
  let channel = @raw_fd.RawFd(descriptor(fd))
  defer channel.close()
  let request = FixedArray::make(9, b'\x00')
  for sequence = 1L; ; sequence = sequence + 1L {
    if sequence > 1L {
      guard channel.read_into_once(request.mut_view()) == 8 &&
        Bytes::from_array(request[:8].to_owned()) ==
        sequence.reinterpret_as_uint64().to_be_bytes() else {
        fail("invalid DNS inspection")
      }
    }
    let actual = @router.Resolvers::decode(installed(server), 1UL)
    guard actual.primary is Some(ip) &&
      actual.alternate is None &&
      @roles.NativeMessage::Resolved(sequence, @linux.process_id(), ip).send(fd) else {
      fail("DNS readback unavailable")
    }
  }
}
