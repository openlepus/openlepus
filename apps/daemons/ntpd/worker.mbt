///|
/// The LAN server reads this snapshot on every datagram. The poll loop is
/// the only writer, so a reply never observes a half-updated quality.
let clock_state : Ref[@ntp.Quality] = Ref(@ntp.Quality::unsynchronized())

///|
/// Re-read the source set every pass. A replacement resets quality and
/// fences any result still in flight from the previous set.
async fn poll() -> Unit {
  let mut sources = read_sources()
  let mut synced = false
  for ;; {
    let next_sources = read_sources()
    if next_sources != sources {
      sources = next_sources
      clock_state.val = @ntp.Quality::unsynchronized()
      synced = false
    }
    let boot_ms = @linux.BootTime.milliseconds()
    let mut best : Sample? = None
    for source in sources {
      best = better(probe(source, boot_ms), best)
    }
    if best is Some(sample) {
      adjust(sample, synced)
      clock_state.val = sample.quality
      synced = true
    } else if synced && !clock_state.val.serves(boot_ms) {
      clock_state.val = @ntp.Quality::unsynchronized()
      synced = false
    }
    @async.sleep(POLL_MS)
  }
}

///|
/// Bind before announcing readiness. The controller consumes the readiness
/// byte once; the role lock and PID file identify this instance for repair.
pub async fn run(args : Array[String]) -> Unit {
  @runtime.require_clock_owner()
  let plan = config(args, @env.get_env_var("OPENLEPUS_LAN"))
  let lock = @runtime.claim(plan.pidfile + ".lock", owner="NTP worker")
  defer lock.close()
  let server = if plan.serve {
    Some(@socket.UdpServer(plan.listen))
  } else {
    None
  }
  defer {
    if server is Some(socket) {
      socket.close()
    }
  }
  @async.with_task_group(group => {
    if server is Some(socket) {
      group.spawn_bg(no_wait=true, () => serve(socket))
    }
    @runtime.publish_pid(plan.pidfile)
    @stdio.stdout.write(b"1")
    poll()
  })
}
