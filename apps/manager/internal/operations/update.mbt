///|
pub async fn update(
  command : @firmware.Command,
  address~ : String?,
  report~ : (@model.Maintenance) -> Unit,
) -> Receipt {
  let log = activity(
    match command {
      Install(_, ..) => Update
      Confirm => SystemConfirm
      Restart(_) => Restart
      Reset | TfReset(_) => Reset
    },
  )
  log.attempt(UpdateFailed, () => {
    let outcome = @firmware.execute(
      command,
      address~,
      record_saved=() => log.record(BootRecordSaved),
      report=stage => {
        report(stage)
        log.progress(stage)
      },
    )
    system_decision(outcome)
  })
}

///|
fn system_decision(outcome : @firmware.Outcome) -> Decision {
  match outcome {
    Busy => Conflict(Busy)
    ControllerUnavailable => Unavailable(ControllerUnavailable)
    StorageUnavailable => Unavailable(StorageUnavailable)
    Unavailable => Forbidden
    Conflict => Conflict(CheckTrial)
    Expired => Conflict(UpdateExpired)
    Confirmed => Confirmed
    WirelessPending => Conflict(WifiPending)
    Invalid => Invalid(UpdateInvalid)
    Restarting => Restarting
    Resetting => Resetting
  }
}
