///|
/// Each owner serializes checks with apply and rollback. The probes see only
/// the current desired value. No credential is copied into a public status.
priv struct Checks[T] {
  kind : @model.NetworkKind
  resources : Array[(@model.NetworkService, @control.Reconciler[T])]
  mut previous : Array[@model.ServiceStatus]?
}

///|
fn wired_checks(wan : String, lan : String) -> Checks[@model.Settings] {
  {
    kind: Wired,
    previous: None,
    resources: [
      (
        LanDhcpDns,
        @control.Reconciler(observe=_ => Daemon::LanDns.status(), repair=s => {
          start_lan_dns(lan, s)
        }),
      ),
      (
        ManagementProxy,
        @control.Reconciler(
          observe=_ => Daemon::Proxy.status(),
          repair=start_proxy,
        ),
      ),
      (
        Forwarding,
        @control.Reconciler(
          observe=_ => forwarding_status(),
          repair=s => enable_forwarding(wan, lan, s),
          // Listing nftables starts a process. Keep it off the fast path.
          interval_ms=10000,
        ),
      ),
    ],
  }
}

///|
fn wireless_checks() -> Checks[@model.WirelessSettings] {
  {
    kind: Wireless,
    previous: None,
    resources: [
      (
        WirelessDhcpDns,
        @control.Reconciler(observe=_ => Daemon::RadioDns.status(), repair=_ => {
          start_wireless_dns()
        }),
      ),
      (
        AccessPoint,
        @control.Reconciler(
          observe=radio_condition,
          repair=s => apply_radio(s),
          timeout_ms=RADIO_APPLY_MS,
        ),
      ),
    ],
  }
}

///|
/// Only independent resources can share a batch. A station reconnect during
/// AP repair needs its DHCP service, so keep the wireless checks ordered.
async fn[T] Checks::sample(
  self : Checks[T],
  trial : @service.Trial[T],
) -> Array[@model.ServiceStatus] {
  guard trial is Confirmed(desired) else {
    for (_, controller) in self.resources {
      controller.invalidate()
    }
    return []
  }
  let tasks : Array[async () -> @model.ServiceStatus] = []
  for (service, controller) in self.resources {
    tasks.push(() => {
      let condition = controller.check(desired)
      { service, condition, repairs: controller.repairs(), }
    })
  }
  match self.kind {
    Wired => @async.all(tasks)
    Wireless => @async.all(tasks, max_concurrency=1)
  }
}

///|
async fn[T] Checks::run(self : Checks[T], trial : @service.Trial[T]) -> Unit {
  let health = self.sample(trial)
  if self.previous != Some(health) {
    @router.publish(Health(self.kind, health))
    self.previous = Some(health)
  }
}
