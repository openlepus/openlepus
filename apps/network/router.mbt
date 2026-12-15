///|
async fn router(board : Board) -> Unit {
  println("startup owner")
  @async.with_task_group(group => {
    let settings = group.spawn(() => {
      let initial = load_wired(board.media)
      println("startup settings")
      initial
    })
    let ports = (board.ports)()
    let { wan, lan, .. } = ports
    println("startup ports")
    let initial = settings.wait()
    ports.activate(initial, boot=true)
    @router.publish(Ports(wan~, lan~))
    @router.publish(Wired(initial, deadline=0))
    @router.checkpoint()
    println("routing ready wan=\{wan} lan=\{lan}")
    let wired_window = board.wired_window
    match board.radio {
      Absent => println("trial windows wired=\{wired_window}")
      Managed(_, window~) =>
        println("trial windows wired=\{wired_window} wireless=\{window}")
    }
    let mut trial : @service.Trial[@model.Settings] = Confirmed(initial)
    let checks = ports.wired_checks()
    // Optional work cannot hold up wired readiness or renew its checkpoint.
    group.spawn_bg(() => mount_data(board.media))
    group.spawn_bg(() => monitor(() => trial.status().0.gateway))
    group.spawn_bg(() => {
      board.radio.run() catch {
        err if @async.is_being_cancelled() => raise err
        _ => {
          @router.clear_wireless()
          println("wireless unavailable")
        }
      }
    })
    for ;; {
      @async.sleep(200)
      if trial is Pending(current, deadline~, ..) {
        let confirmed = @router.wired.take_confirmation(current, deadline)
        match trial.decide(uptime(), confirmed~) {
          Keep => ()
          Restore(good) => {
            restore(WIRED_APPLY_MS, () => ports.activate(good))
            trial = Confirmed(good)
            @router.publish(Wired(good, deadline=0))
            println("settings restored")
          }
          Persist(candidate) =>
            if wired_store.save(candidate) {
              trial = Confirmed(candidate)
              @router.publish(Wired(candidate, deadline=0))
              println("settings committed")
            } else {
              println("settings save failed, still pending")
            }
        }
      }
      if trial is Confirmed(good) && @router.wired.request() is Some(next) {
        if next.problem() is None {
          // Let nginx complete the HTTP 202 response before its listener moves.
          @async.sleep(400)
          try {
            @async.with_timeout(WIRED_APPLY_MS, () => ports.activate(next))
            let deadline = uptime() + wired_window
            trial = Pending(next, saved=good, deadline~)
            @router.publish(Wired(next, deadline~))
            println("settings pending")
            if !next.allow_http && board.station_probe is Some(probe) {
              group.spawn_bg(probe)
            }
          } catch {
            _ => {
              restore(WIRED_APPLY_MS, () => ports.activate(good))
              trial = Confirmed(good)
              @router.publish(Wired(good, deadline=0))
              println("settings apply failed, restored")
            }
          }
        }
        @router.wired.finish()
      }
      // Only this loop attests progress. An independent timer or gateway
      // monitor could keep reporting success while requests are stuck.
      @router.checkpoint()
      checks.run(trial)
      @router.checkpoint()
    }
  })
}
