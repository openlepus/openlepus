///|
pub async fn configure(
  change : @router.Change,
  address~ : String?,
  changed~ : () -> Unit,
) -> Receipt {
  let log = activity(
    match change {
      Wired(_) | Confirm(Wired, _) => Wired
      Wireless(_) | Confirm(Wireless, _) => Wireless
    },
  )
  log.attempt(SettingsFailed, () => {
    let outcome = @router.configure(
      change,
      address~,
      operation=log.operation,
      changed~,
    )
    network_decision(outcome)
  })
}

///|
fn network_decision(outcome : @router.Outcome) -> Decision {
  match outcome {
    Busy => Conflict(SettingsBusy)
    ControllerUnavailable => Unavailable(ControllerUnavailable)
    StorageUnavailable => Unavailable(StorageUnavailable)
    Updating => Conflict(UpdatePending)
    Reconnect => Conflict(Reconnect)
    Expired => Conflict(TrialExpired)
    Pending => Conflict(TrialPending)
    WirelessUnavailable => Unavailable(WifiUnavailable)
    Invalid(problem) => Invalid(Problem(problem))
    LeaseConflict => Invalid(LeaseConflict)
    Saving => Accepted(Saving)
    WirelessApplying => Accepted(WifiApplying)
    Switching(lan) =>
      Accepted(
        Switching(address=lan, seconds=@model.NETWORK_TRIAL_SECONDS.to_string()),
      )
  }
}
