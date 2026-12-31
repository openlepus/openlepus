///|
/// Each owner serializes checks with apply and rollback. The probes see only
/// the current desired value. No credential is copied into a public status.
priv struct Checks[T] {
  kind : @model.NetworkKind
  resources : Array[(@model.NetworkService, @control.Reconciler[T])]
  mut previous : Array[@model.ServiceStatus]?
}

///|
fn Wired::wired_checks(self : Wired) -> Checks[@model.Settings] {
  {
    kind: Wired,
    previous: None,
    resources: [
      (
        LanDhcpDns,
        @control.Reconciler(observe=s => self.services.status(s.lan), repair=s => {
          self.start_lan_dns(s, repair=true)
        }),
      ),
      (
        ManagementProxy,
        @control.Reconciler(observe=_ => Daemon::Httpd.status(), repair=s => {
          if @roles.supervised_lan() is None {
            self.start_httpd(s)
          }
        }),
      ),
      (
        Forwarding,
        @control.Reconciler(
          observe=s => self.forwarding_status(s),
          repair=s => self.enable_forwarding(s),
          interval_ms=10000,
        ),
      ),
    ],
  }
}

///|
fn wireless_checks(services : Listeners?) -> Checks[@model.WirelessSettings] {
  let checks : Checks[@model.WirelessSettings] = {
    kind: Wireless,
    previous: None,
    resources: [],
  }
  if services is Some(listeners) {
    checks.resources.push(
      (
        WirelessDhcpDns,
        @control.Reconciler(
          observe=s => {
            if s.enabled {
              listeners.status(lab_wireless.address)
            } else {
              Disabled
            }
          },
          repair=_ => {
            listeners.launch(role => listeners.radio_plan(role), repair=true)
          },
        ),
      ),
    )
  }
  checks.resources.push(
    (
      AccessPoint,
      @control.Reconciler(
        observe=radio_condition,
        repair=s => {
          // Restore bridge isolation without disconnecting a healthy station.
          if services is None &&
            s.enabled &&
            !@netlink.Policy::Station.installed() {
            @netlink.Policy::Station.install()
          } else {
            apply_radio(services, s)
          }
        },
        timeout_ms=RADIO_APPLY_MS,
      ),
    ),
  )
  checks
}

///|
/// Only independent resources can share a batch. A station reconnect during
/// AP repair needs its DHCP service, so keep the wireless checks ordered.
async fn[T] Checks::sample(
  self : Checks[T],
  trial : @service.Trial[T],
  record~ : (@model.NetworkService, @model.EventKind) -> Unit = (_, _) => (),
) -> Array[@model.ServiceStatus] {
  guard trial is Confirmed(desired) else {
    for (_, controller) in self.resources {
      controller.invalidate()
    }
    self.previous = Some([])
    return []
  }
  let tasks : Array[async () -> @model.ServiceStatus] = []
  for i, (service, controller) in self.resources {
    tasks.push(() => {
      guard controller.poll(desired, record=kind => record(service, kind))
        is Some(condition) else {
        guard self.previous is Some(statuses) && i < statuses.length() else {
          fail("missing service observation")
        }
        return statuses[i]
      }
      let at = Some(@metrics.uptime_seconds()) catch {
        err if @async.is_being_cancelled() => raise err
        _ => None
      }
      { service, condition, at, repairs: controller.repairs(), }
    })
  }
  let health = match self.kind {
    Wired => @async.all(tasks)
    Wireless => @async.all(tasks, max_concurrency=1)
  }
  self.previous = Some(health)
  health
}

///|
async fn[T] Checks::run(self : Checks[T], trial : @service.Trial[T]) -> Unit {
  let previous = self.previous
  let health = self.sample(trial, record=(service, kind) => {
    network_log.record(Service(service), kind)
  })
  if previous != Some(health) {
    @router.publish(Health(self.kind, health))
  }
}
