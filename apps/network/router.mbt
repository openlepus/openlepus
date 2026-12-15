///|
async fn router(board : Board) -> Unit {
  println("startup owner")
  let restarting = @router.begin_owner()
  @async.with_task_group(group => {
    let settings = group.spawn(() => {
      let initial = load_wired(board.media)
      println("startup settings")
      initial
    })
    let ports = (board.ports)()
    let { wan, lan, .. } = ports
    let wireless_subnet = ports.wireless_subnet()
    println("startup ports")
    let (initial, interrupted) = settings.wait()
    let owner = Persistence::new(
      { ..wired_store, inject: board.store_fault, },
      initial,
      interrupted,
    )
    async fn reapply(value : @model.Settings) -> Unit {
      @async.with_timeout(WIRED_APPLY_MS, () => ports.activate(value, Restore))
    }
    ports.activate(initial, if restarting { Restore } else { Boot })
    @router.publish(Ports(wan~, lan~, wireless_subnet~))
    @router.publish(Wired(initial, deadline=0, trial_id=None))
    @router.publish(Storage(Wired, owner.state))
    @router.publish(Storage(Wireless, Ready))
    @router.checkpoint()
    println("routing ready wan=\{wan} lan=\{lan}")
    let wired_window = board.wired_window
    match board.radio {
      Absent => println("trial windows wired=\{wired_window}")
      Managed(_, window~) =>
        println("trial windows wired=\{wired_window} wireless=\{window}")
    }
    let checks = ports.wired_checks()
    // Optional work cannot hold up wired readiness or renew its checkpoint.
    group.spawn_bg(() => mount_data(board.media))
    group.spawn_bg(() => monitor(() => owner.trial.status().0.gateway))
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
      if board.lab_control is Some(inspect) {
        inspect(Observe)
      }
      let previous = owner.state
      let pending = owner.trial is Pending(_, ..)
      match
        owner.advance(
          confirm=(_, deadline, trial_id) => {
            @router.wired.take_confirmation(trial_id, deadline) &&
            @router.storage_allows(Some(Wired))
          },
          apply=value => {
            if board.lab_control is Some(inspect) {
              inspect(Rollback)
            }
            reapply(value)
          },
        ) {
        Keep =>
          // Restoring the active LAN can succeed while repairing the
          // saved record still fails. Publish both facts independently.
          if pending && owner.trial is Confirmed(good) {
            @router.publish(Storage(Wired, owner.state))
            @router.publish(Wired(good, deadline=0, trial_id=None))
          }
        Restore(good) => {
          @router.publish(Wired(good, deadline=0, trial_id=None))
          println("settings restored")
        }
        Persist(candidate) => {
          @router.publish(Wired(candidate, deadline=0, trial_id=None))
          println("settings committed")
        }
      }
      if owner.state != previous {
        @router.publish(Storage(Wired, owner.state))
      }
      if owner.can_apply() &&
        @router.wired.request() is Some(next) &&
        @router.storage_allows(None) {
        if next.problem(wireless=wireless_subnet) is None {
          // Let nginx complete the HTTP 202 response before its listener moves.
          @async.sleep(400)
          try {
            @async.with_timeout(WIRED_APPLY_MS, () => {
              ports.activate(next, Trial)
            })
            if board.lab_control is Some(inspect) {
              inspect(Activation)
            }
            let deadline = uptime() + wired_window
            owner.begin(next, deadline)
            @router.publish(Storage(Wired, owner.state))
            @router.publish(Wired(next, deadline~, trial_id=owner.trial.id()))
            println("settings pending")
            if !next.allow_http && board.station_probe is Some(probe) {
              group.spawn_bg(probe)
            }
          } catch {
            err if @async.is_being_cancelled() => raise err
            _ => {
              if owner.rollback(reapply) is Restore(good) {
                @router.publish(Wired(good, deadline=0, trial_id=None))
                println("settings apply failed, restored")
              }
              @router.publish(Storage(Wired, owner.state))
            }
          }
        }
        @router.wired.finish()
      }
      // Only this loop attests progress. An independent timer or gateway
      // monitor could keep reporting success while requests are stuck.
      @router.checkpoint()
      if owner.state != RestoreFailed {
        checks.run(owner.trial)
      }
      @router.checkpoint()
    }
  })
}
