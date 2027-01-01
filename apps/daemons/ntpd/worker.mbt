///|
/// The LAN server reads this snapshot on every datagram. Installing a new
/// revision revokes quality before a retired probe can complete.
let clock_state : Ref[@ntp.Quality] = Ref(@ntp.Quality::unsynchronized())

///|
let active_sources : Ref[@router.TimeSources] = Ref({
  revision: 0UL,
  addresses: [],
})

///|
/// Return false before applying a result from a retired publication. Check
/// after every wait, not just after the whole set has been probed.
async fn collect(
  selected : @router.TimeSources,
  read : () -> @router.TimeSources,
  query : async (String, Int64) -> Sample?,
  apply : (Sample) -> Unit raise,
  boot_ms : Int64,
) -> Bool {
  let mut best : Sample? = None
  for source in selected.addresses {
    let candidate = query(source, boot_ms) catch {
      err if @async.is_being_cancelled() => raise err
      _ => None
    }
    guard read() == selected else { return false }
    best = better(candidate, best)
  }
  if best is Some(sample) {
    apply(sample)
  }
  true
}

///|
fn descriptor(value : Int32) -> @types.Fd = "%identity"

///|
priv enum SourceChannel {
  Pipes
  Supervisor(@raw_fd.RawFd)
}

///|
async fn SourceChannel::receive(self : SourceChannel) -> Bytes {
  match self {
    Pipes => @stdio.stdin.read_exactly(@router.TIME_FRAME)
    Supervisor(channel) => {
      // A packet socket discards any unread suffix. Reserve a spare byte
      // so an oversized packet cannot install a valid prefix.
      let frame = FixedArray::make(@router.TIME_FRAME + 1, b'\x00')
      guard channel.read_into_once(frame.mut_view()) == @router.TIME_FRAME else {
        fail("invalid clock source packet")
      }
      Bytes::from_array(frame[:@router.TIME_FRAME].to_owned())
    }
  }
}

///|
async fn SourceChannel::acknowledge(
  self : SourceChannel,
  installed : Bytes,
) -> Unit {
  match self {
    Pipes => @stdio.stdout.write(installed)
    Supervisor(channel) => {
      guard channel.write_once(installed[:]) == installed.length() else {
        fail("clock source readback unavailable")
      }
    }
  }
}

///|
/// Each revision owns its outstanding probe. Invalidate quality before
/// yielding and join the retired probe before acknowledging the next set.
async fn SourceChannel::follow(
  self : SourceChannel,
  fixture_slew : ((Int64) -> Unit raise)?,
  query~ : async (String, Int64) -> Sample? = probe,
) -> Unit {
  let mut frame = self.receive()
  for revision = 1UL; ; revision = revision + 1UL {
    let current = @router.TimeSources::decode(frame, revision)
    active_sources.val = current
    clock_state.val = @ntp.Quality::unsynchronized()
    self.acknowledge(active_sources.val.installed(@linux.process_id()))
    @async.with_task_group(group => {
      if !current.addresses.is_empty() {
        group.spawn_bg(no_wait=true, () => {
          for ;; {
            guard collect(
              current,
              () => active_sources.val,
              query,
              sample => {
                clock_state.val = @ntp.Quality::unsynchronized()
                if fixture_slew is Some(write) && adjust(sample, write) {
                  clock_state.val = sample.quality
                }
              },
              @linux.BootTime.milliseconds(),
            ) else {
              return
            }
            @async.sleep(POLL_MS)
          }
        })
      }
      frame = self.receive()
      active_sources.val = { revision: 0UL, addresses: [], }
      clock_state.val = @ntp.Quality::unsynchronized()
    })
  }
}

///|
/// Bind before announcing readiness. The controller consumes the readiness
/// byte once; the role lock and PID file identify this instance for repair.
pub async fn run(
  args : Array[String],
  fixture_slew? : (Int64) -> Unit raise,
) -> Unit {
  @runtime.require_clock_owner()
  let supervisor = @roles.supervised_lan()
  let plan : Config = if supervisor is Some(fd) {
    guard @roles.NativeMessage::receive(fd)
      is Endpoint(1L, Clock, Start(address)) else {
      fail("missing NTP observer binding")
    }
    { pidfile: "/run/ntp.pid", listen: endpoint(address), serve: false, }
  } else {
    config(
      args,
      @env.get_env_var("OPENLEPUS_LAN"),
      @env.get_env_var("OPENLEPUS_WAN"),
      virt=@roles.installed_virt(),
    )
  }
  guard plan.serve == (fixture_slew is Some(_)) else {
    fail("NTP service requires the isolated fixture")
  }
  let lock = @runtime.claim(plan.pidfile + ".lock", owner="NTP worker")
  defer lock.close()
  let server = if plan.serve {
    Some(@socket.UdpServer(plan.listen))
  } else {
    None
  }
  defer (if server is Some(socket) { socket.close() })
  @async.with_task_group(group => {
    if server is Some(socket) {
      group.spawn_bg(no_wait=true, () => serve(socket))
    }
    @runtime.publish_pid(plan.pidfile)
    if supervisor is Some(fd) {
      guard @roles.endpoint_ready(Clock) else {
        fail("NTP supervisor disconnected")
      }

      let channel = @raw_fd.RawFd(descriptor(fd))
      defer channel.close()
      SourceChannel::Supervisor(channel).follow(None)
    } else {
      @stdio.stdout.write(b"1")
      SourceChannel::Pipes.follow(fixture_slew)
    }
  })
}
