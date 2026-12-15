///|
#derive(Eq, Debug)
pub(all) enum Outcome {
  Busy
  ControllerUnavailable
  StorageUnavailable
  Updating
  Reconnect
  Expired
  Pending
  WirelessUnavailable
  Invalid(@model.SettingsProblem)
  LeaseConflict
  Saving
  Switching(String)
  WirelessApplying
}

///|
pub async fn changes_blocked() -> Bool {
  slot() == Some(Recovery) || trial_boot() || restarting()
}

///|
/// The controller checks the token again against its own monotonic deadline.
/// An accepted request means queued, never committed.
pub async fn configure(
  change : Change,
  address~ : String?,
  changed~ : () -> Unit,
) -> Outcome {
  let outcome = with_change(Outcome::Busy, unavailable=ControllerUnavailable, () => {
    let confirm = match change {
      Confirm(kind, ..) => Some(kind)
      Wired(_) | Wireless(_) => None
    }
    guard storage_allows(confirm) else { return StorageUnavailable }
    guard is_router() && !changes_blocked() else { return Updating }
    let (wired_deadline, active) = active_settings()
    guard address == Some(active.lan) else { return Reconnect }
    let kind : @model.NetworkKind = match change {
      Confirm(kind, ..) => kind
      Wired(_) => Wired
      Wireless(_) => Wireless
    }
    let current = match kind {
      Wired => wired_deadline
      Wireless =>
        wireless_status().deadline catch {
          _ => return WirelessUnavailable
        }
    }
    match change {
      Confirm(_, deadline~) => {
        guard deadline > 0 &&
          deadline == current &&
          @metrics.uptime_seconds() < deadline.to_uint64() else {
          return Expired
        }
        let (path, token) = match kind {
          Wired => (wired.confirmation, (wired.token)(active, deadline))
          Wireless => (wireless.confirmation, wireless_token(deadline))
        }
        replace(path, token, permission=0o600)
        Saving
      }
      _ if current != 0 => Pending
      Wired(settings) => {
        if wired.pending() {
          return Pending
        }
        if settings.problem() is Some(problem) {
          return Invalid(problem)
        }
        if leases().any(lease => lease.address == settings.lan) {
          return LeaseConflict
        }
        wired.submit(settings)
        Switching(settings.lan)
      }
      Wireless(settings) => {
        if wireless.pending() {
          return Pending
        }
        if settings.problem() is Some(problem) {
          return Invalid(problem)
        }
        wireless.submit(settings)
        WirelessApplying
      }
    }
  })
  if outcome is (Switching(_) | WirelessApplying | Saving) {
    changed()
  }
  outcome
}
