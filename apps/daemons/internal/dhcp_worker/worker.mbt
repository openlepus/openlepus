///|
pub(all) enum Input {
  Idle
  Datagram(@dhcp.Request?)
  Observed(@dhcp.AddressCheck, @dhcp.Evidence)
}

///|
/// One UDP reader and at most four observers rendezvous with one writer.
/// Each producer holds at most one input. There is no buffered backlog.
/// Stop and join the producers before retiring the engine on every exit.
pub async fn serve(
  engine : @dhcp.Engine,
  receive~ : async () -> Input,
  counts? : Observation,
  clock~ : () -> UInt64 raise,
  probe~ : async (@dhcp.AddressCheck) -> @dhcp.Evidence,
  checkpoint~ : async (@dhcp.Snapshot, @dhcp.Snapshot, UInt64) -> Bool,
  send~ : (@dhcp.PendingReply) -> Unit raise,
) -> Unit {
  defer engine.stop()
  let inbox : @async.Queue[Input] = @async.Queue(kind=Blocking(0))
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      for ;; {
        inbox.put(receive())
      }
    })
    let mut state = engine.snapshot().unwrap()
    let mut checking = 0
    for ;; {
      let event = inbox.get()
      guard !@async.is_being_cancelled() else { return }
      if counts is Some(trace) {
        match event {
          Datagram(_) => trace.received = (trace.received + 1).min(65535)
          Idle if checking == 0 => report(trace.sample())
          _ => ()
        }
      }
      let now = clock()
      let expired = engine.tick(now)
      let action = match event {
        Idle | Datagram(None) if !expired => continue
        Idle | Datagram(None) => @dhcp.Done(None)
        Datagram(Some(req)) => engine.begin(now, req)
        Observed(check, evidence) => {
          checking -= 1
          check.finish(now, evidence)
        }
      }
      // Never wait for capacity. Shed only checks for new addresses,
      // keeping renewals and previously checked offers serviceable.
      let action = match action {
        Check(check) if checking >= @dhcp.MAX_CHECKS =>
          check.finish(now, Inconclusive)
        _ => action
      }
      // Persist an occupied address before probing its alternative, even
      // if the next observation never completes or the worker is stopped.
      guard engine.snapshot() is Some(next) && checkpoint(state, next, now) else {
        return
      }
      state = next
      match action {
        Check(check) => {
          checking += 1
          group.spawn_bg(no_wait=true, () => {
            inbox.put(Observed(check, probe(check)))
          })
        }
        Done(Some(reply)) => send(reply)
        Done(None) => ()
      }
      @async.pause()
    }
  })
}
