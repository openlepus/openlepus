///|
/// The LAN server reads this snapshot on every datagram. The poll loop is
/// the only writer, so a reply never observes a half-updated quality.
let clock_state : Ref[@ntp.Quality] = Ref(@ntp.Quality::unsynchronized())

///|
let active_sources : Ref[Sources] = Ref(sources(""))

///|
/// Return false before applying a result from a retired publication. Check
/// after every wait, not just after the whole set has been probed.
async fn collect(
  selected : Sources,
  read : async () -> Sources,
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
/// Configuration is checked every 200 ms even between upstream polls. LAN
/// replies independently validate the publication before using its quality.
async fn poll(fixture_slew : ((Int64) -> Unit raise)?) -> Unit {
  let mut next_poll = 0L
  for ;; {
    let current = read_sources()
    if current != active_sources.val {
      active_sources.val = current
      clock_state.val = @ntp.Quality::unsynchronized()
      next_poll = 0L
    }
    let now = @linux.BootTime.milliseconds()
    if now >= next_poll {
      let accepted = collect(
        current,
        read_sources,
        probe,
        sample => {
          clock_state.val = @ntp.Quality::unsynchronized()
          if fixture_slew is Some(write) && adjust(sample, write) {
            clock_state.val = sample.quality
          }
        },
        now,
      )
      if !accepted {
        clock_state.val = @ntp.Quality::unsynchronized()
      }
      next_poll = @linux.BootTime.milliseconds() + POLL_MS.to_int64()
    }
    @async.sleep(200)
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
    if supervisor is Some(_) {
      guard @roles.endpoint_ready(Clock) else {
        fail("NTP supervisor disconnected")
      }
    } else {
      @stdio.stdout.write(b"1")
    }
    poll(fixture_slew)
  })
}
