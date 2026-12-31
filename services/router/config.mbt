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
/// Check the slot inside the change gate, before reading the trial. A prior
/// request may still be saving even if the public trial has not changed yet.
async fn[T] Inbox::with_confirmation_slot(
  self : Inbox[T],
  work : async () -> Outcome,
) -> Outcome {
  guard !self.confirming() else { return Busy }
  work()
}

///|
/// The controller checks the token again against its own monotonic deadline.
/// An accepted request means queued, never committed.
pub async fn configure(
  change : Change,
  address~ : String?,
  changed~ : () -> Unit,
  operation~ : String? = None,
) -> Outcome {
  // Capture the target before checking authority. A replacement that races
  // validation must never inherit this request.
  let generation = match change {
    Confirm(Wired, _) | Wired(_) => Some(wired.generation()) catch { _ => None }
    Confirm(Wireless, _) | Wireless(_) =>
      Some(wireless.generation()) catch {
        _ => None
      }
  }
  async fn submit() -> Outcome {
    let confirm = match change {
      Confirm(kind, _) => Some(kind)
      Wired(_) | Wireless(_) => None
    }
    guard storage_allows(confirm) else { return StorageUnavailable }
    guard is_router() && !changes_blocked() else { return Updating }
    let { deadline: wired_deadline, trial_id: wired_id, settings: active, .. } = live.active()
    guard address == Some(active.lan) else { return Reconnect }
    let kind : @model.NetworkKind = match change {
      Confirm(kind, _) => kind
      Wired(_) => Wired
      Wireless(_) => Wireless
    }
    let (current, trial_id) = match kind {
      Wired => (wired_deadline, wired_id)
      Wireless => {
        let radio = wireless_status() catch { _ => return WirelessUnavailable }
        (radio.deadline, radio.trial_id)
      }
    }
    match change {
      Confirm(_, ack) => {
        guard ack.matches(trial_id, current) &&
          @metrics.uptime_seconds() < current.to_uint64() else {
          return Expired
        }
        guard generation is Some(owner) else { return ControllerUnavailable }
        let path = match kind {
          Wired => wired.confirmation
          Wireless => wireless.confirmation
        }
        submit_owned(path, owner, ack.encode(), operation)
        Saving
      }
      _ if current != 0 => Pending
      Wired(settings) => {
        if wired.pending() {
          return Pending
        }
        if settings.problem(
            wireless=live.ports().wireless_subnet,
            rollback_lan=Some(active.lan),
          )
          is Some(problem) {
          return Invalid(problem)
        }
        if !native_dhcp() && !settings.retains_reservations(active) {
          return Invalid(ReservationUnavailable)
        }
        if native_dhcp() &&
          settings.reservations != active.reservations &&
          live.lease_storage() != Ready {
          return StorageUnavailable
        }
        let conflict = lease_conflict(settings) catch {
          err if @async.is_being_cancelled() => raise err
          _ => return StorageUnavailable
        }
        if conflict {
          return if settings.reservations.is_empty() {
            LeaseConflict
          } else {
            Invalid(ReservationConflict)
          }
        }
        guard generation is Some(owner) else { return ControllerUnavailable }
        wired.submit(settings, owner, operation~)
        Switching(settings.lan)
      }
      Wireless(settings) => {
        if wireless.pending() {
          return Pending
        }
        if settings.problem() is Some(problem) {
          return Invalid(problem)
        }
        guard generation is Some(owner) else { return WirelessUnavailable }
        wireless.submit(settings, owner, operation~)
        WirelessApplying
      }
    }
  }
  let outcome = with_change(Outcome::Busy, unavailable=ControllerUnavailable, () => {
    // Serialize the inbox write with PID 1 replacing this manager from
    // the local console. The controller continues to own accepted trials.
    let lease = match @roles.ChangeLease::acquire() {
      Acquired(lease) => lease
      Busy => return Busy
      Unavailable => return ControllerUnavailable
    }
    defer lease.close()
    match change {
      Confirm(Wired, _) => wired.with_confirmation_slot(submit)
      Confirm(Wireless, _) => wireless.with_confirmation_slot(submit)
      Wired(_) | Wireless(_) => submit()
    }
  })
  if outcome is (Switching(_) | WirelessApplying | Saving) {
    changed()
  }
  outcome
}
