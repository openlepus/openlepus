///|
let network_log : @journal.Writer = @journal.Writer(Network)

///|
async fn router(
  board : Board,
  on_ready~ : (@async.TaskGroup) -> Unit raise = _ => (),
  on_tick~ : (async () -> Unit)? = None,
  control~ : Bool = false,
) -> Unit {
  println("startup owner")
  if board.media is BpiR3Sd {
    prepare_bpi_r3()
  }
  // Linux defaults to an empty ping group range. Allow only group 0 to use
  // ICMP datagram sockets; diagnostic unavailability must not block routing.
  @fs.write_text("/proc/sys/net/ipv4/ping_group_range", "0 0\n") catch {
    err if @async.is_being_cancelled() => raise err
    _ => println("ICMP datagram probes unavailable")
  }
  let restarting = @router.begin_owner()
  @async.with_task_group(group => {
    group.spawn_bg(() => network_log.serve())
    let settings = group.spawn(() => {
      let initial = load_wired(board)
      println("startup settings")
      initial
    })
    let ports = (board.ports)()
    ports.services.attach(group)
    group.add_defer(() => ports.close_clock())
    let { wan, lan, .. } = ports
    let wireless_subnet = ports.wireless_subnet()
    println("startup ports")
    let owner = settings.wait()
    let mut restart_control = if control {
      RestartControl::open()
    } else {
      None
    }
    if control && restart_control is None {
      println("restart control unavailable")
    }
    defer (if restart_control is Some(service) { service.close() })
    let initial = owner.trial.status().0
    let client : WanClient = {
      carrier: WanCarrier::new(),
      ports,
      session: None,
      plan: WanPlan::initial(initial.initial_uplink()),
      discovery: Discovery::ready(),
      dirty: false,
    }
    group.add_defer(() => client.stop())
    async fn reapply(value : @model.Settings) -> Unit {
      @async.with_timeout(WIRED_APPLY_MS, () => {
        client.activate(
          value,
          Restore,
          previous=match owner.trial {
            Pending(active, _, _, _) => Some(active)
            Confirmed(_) => None
          },
        )
      })
    }
    async fn publish_active() -> Unit {
      let (settings, deadline) = owner.trial.status()
      @router.publish(
        Wired(
          settings,
          uplink=client.plan.link,
          deadline~,
          trial_id=owner.trial.id(),
          setup_lan=if owner.setup { Some(initial.lan) } else { None },
        ),
      )
    }
    // A new inbox generation rejects work from the previous owner.
    // Retain a trial only after checking the installed path. If it no
    // longer matches, reconcile from the last confirmed value instead.
    let pilot = @roles.supervised_lan() is Some(_)
    let mode : Activation = if !restarting {
      Boot
    } else if pilot &&
      owner.can_apply() &&
      @router.interrupted_wired(initial, now=uptime()) is Some(trial) &&
      trial is Pending(candidate, _, deadline, _) &&
      ports.retains(candidate) &&
      uptime() < deadline {
      owner.trial = trial
      Retain
    } else if pilot &&
      initial.wan_mode == Dhcp &&
      initial.problem(wireless=wireless_subnet) is None &&
      @netlink.lan_matches(wan, lan, initial.port(Lan)) &&
      ports.forwarding_status(initial) == Ready {
      // The confirmed LAN may survive Network. A lease from its previous
      // DHCP session cannot establish the new owner's WAN state.
      ports.clear_wan()
      Retain
    } else if ports.retains(initial, repair_forwarding=pilot) {
      Retain
    } else {
      Restore
    }
    client.activate(owner.trial.status().0, mode)
    // A slow handshake must not publish an expired trial as confirmable.
    if owner.trial is Pending(_, _, deadline, _) && uptime() >= deadline {
      guard owner.rollback(reapply) is Restore(_) else {
        fail("expired trial recovery failed")
      }
    }
    @router.publish(Ports(wan~, lan~, wireless_subnet~))
    publish_active()
    @router.publish(Storage(Wired, owner.state))
    @router.publish(Storage(Wireless, Ready))
    @router.checkpoint()
    if board.media is BpiR3Sd &&
      @env.get_env_var("OPENLEPUS_COMPACT_TRIAL") is Some(id) {
      confirm_compact(id) catch {
        err if @async.is_being_cancelled() => raise err
        err => println("Compact confirmation unavailable: \{err}")
      }
    }
    println("routing ready wan=\{wan} lan=\{lan}")
    let wired_window = board.wired_window
    match board.radio {
      Absent => println("trial windows wired=\{wired_window}")
      Managed(_, window~) =>
        println("trial windows wired=\{wired_window} wireless=\{window}")
    }
    let checks = ports.wired_checks()
    // Readiness of the clock process is separate from synchronization. Keep
    // its repair policy independent of DNS, DHCP and management health.
    let clock_owner = @control.Reconciler(
      observe=(_ : @model.Settings) => {
        if ports.time_pending {
          Drifted
        } else {
          Daemon::Ntpd.status()
        }
      },
      repair=s => {
        if @roles.supervised_lan() is Some(fd) {
          if ports.time_pending {
            ports.publish_time(fd)
          }
        } else {
          ports.start_ntp(s)
        }
      },
      timeout_ms=WIRED_APPLY_MS,
    )
    // Optional work cannot hold up wired readiness or renew its checkpoint.
    on_ready(group)
    if restart_control is Some(_) {
      group.spawn_bg(() => ignore(@restart.notify_supervisor_ready()))
    }
    group.spawn_bg(() => mount_data(board.media))
    group.spawn_bg(() => monitor(() => client.plan.link.gateway))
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
      if on_tick is Some(poll) {
        poll()
      }
      if board.lab_control is Some(inspect) {
        inspect(Observe(ports.services))
      }
      if restart_control is Some(service) {
        service.poll(ports, owner) catch {
          err if @async.is_being_cancelled() => raise err
          _ => {
            service.close()
            restart_control = None
            println("restart control unavailable")
          }
        }
      }
      owner.poll(
        @router.wired,
        // Periodic repair is suspended during trials. The confirmation
        // must observe the path again before the final deadline check.
        ready=candidate => {
          !pilot ||
          (client.trial_ready(candidate) catch {
            err if @async.is_being_cancelled() => raise err
            _ => false
          })
        },
        apply=value => {
          if board.lab_control is Some(inspect) {
            inspect(Rollback)
          }
          reapply(value)
        },
        publish=decision => {
          if owner.trial is Confirmed(_) {
            publish_active()
          }
          match decision {
            Keep => ()
            Restore(_) => println("settings restored")
            Persist(_) => println("settings committed")
          }
        },
      )
      let mut operation = None
      if owner.can_apply() &&
        @router.wired.request(operation=id => operation = id) is Some(next) &&
        @router.storage_allows(None) {
        if next.problem(
            wireless=wireless_subnet,
            rollback_lan=Some(owner.trial.status().0.lan),
          )
          is None {
          owner.applying(operation)
          // Let the HTTPS worker finish sending 202 before its listener moves.
          @async.sleep(400)
          try {
            @async.with_timeout(WIRED_APPLY_MS, () => {
              client.activate(
                next,
                Trial,
                previous=Some(owner.trial.status().0),
              )
            })
            if board.lab_control is Some(inspect) {
              inspect(Activation)
            }
            let deadline = uptime() + wired_window
            owner.begin(next, deadline)
            @router.publish(Storage(Wired, owner.state))
            publish_active()
            println("settings pending")
            if !next.allow_http && board.station_probe is Some(probe) {
              group.spawn_bg(probe)
            }
          } catch {
            err if @async.is_being_cancelled() => raise err
            _ => {
              (owner.record)(Failed, operation)
              if owner.rollback(reapply) is Restore(_) {
                publish_active()
                println("settings apply failed, restored")
              }
              @router.publish(Storage(Wired, owner.state))
            }
          }
        } else {
          (owner.record)(Rejected, operation)
        }
        @router.wired.finish()
      }
      // Only this loop attests progress. An independent timer or gateway
      // monitor could keep reporting success while requests are stuck.
      @router.checkpoint()
      if owner.state != RestoreFailed {
        if client.poll(owner.trial.status().0) {
          publish_active()
        }
        checks.run(owner.trial)
        if owner.trial is Confirmed(settings) {
          ignore(clock_owner.poll(settings))
        } else {
          clock_owner.invalidate()
        }
      }
      @router.checkpoint()
    }
  })
}
