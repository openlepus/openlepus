///|
async fn router() -> Unit {
  println("startup owner")
  @async.with_task_group(group => {
    let settings = group.spawn(() => {
      let initial = load_wired()
      println("startup settings")
      initial
    })
    let (wan, lan) = discover_ports()
    println("startup ports")
    let initial = settings.wait()
    activate(wan, lan, initial, boot=true)
    @router.publish(Ports(wan~, lan~))
    @router.publish(Wired(initial, deadline=0))
    @router.checkpoint()
    println("routing ready wan=\{wan} lan=\{lan}")
    let (wired_window, wireless_window) = trial_windows(
      @env.get_env_var("OPENLEPUS_STATION"),
      @env.get_env_var("OPENLEPUS_TRIAL"),
    )
    println("trial windows wired=\{wired_window} wireless=\{wireless_window}")
    let mut trial : @service.Trial[@model.Settings] = Confirmed(initial)
    let checks = wired_checks(wan, lan)
    // Optional work cannot hold up wired readiness or renew its checkpoint.
    group.spawn_bg(mount_data)
    group.spawn_bg(() => monitor(() => trial.status().0.gateway))
    group.spawn_bg(() => {
      run_radio(wireless_window) catch {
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
            restore(WIRED_APPLY_MS, () => activate(wan, lan, good))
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
            @async.with_timeout(WIRED_APPLY_MS, () => activate(wan, lan, next))
            let deadline = uptime() + wired_window
            trial = Pending(next, saved=good, deadline~)
            @router.publish(Wired(next, deadline~))
            println("settings pending")
            if !next.allow_http &&
              @env.get_env_var("OPENLEPUS_STATION") == Some("verify") {
              group.spawn_bg(() => {
                probe_station() catch {
                  _ => println("station probe failed")
                }
              })
            }
          } catch {
            _ => {
              restore(WIRED_APPLY_MS, () => activate(wan, lan, good))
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
