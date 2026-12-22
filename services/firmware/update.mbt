///|
const UPLOAD_TIMEOUT_MS = 120000

///|
/// The caller supplies an authorized operation, never a disk or a target slot.
pub(all) enum Command {
  Install(&@io.BinaryReader, length~ : Int32?)
  Confirm
  Restart(@model.RestartRequest)
  Reset
  TfReset(@model.RestartRequest)
}

///|
pub(all) enum Outcome {
  Busy
  ControllerUnavailable
  StorageUnavailable
  Unavailable
  Conflict
  Expired
  Confirmed
  WirelessPending
  Invalid
  Restarting
  Resetting
}

///|
/// This lease is shared with the network owner's service replacement. Keep
/// it for the entire write, and release it on cancellation or failure.
async fn with_firmware_lease(work : async () -> Outcome) -> Outcome {
  let lease = match @roles.ChangeLease::acquire() {
    Acquired(lease) => lease
    Busy => return Busy
    Unavailable => return Unavailable
  }
  defer lease.close()
  work()
}

///|
pub async fn execute(
  command : Command,
  address~ : String?,
  report~ : (@model.Maintenance) -> Unit,
  record_saved~ : () -> Unit = () => (),
) -> Outcome {
  let slot = @router.slot()
  let tf = @router.direct_tf()
  guard (if tf {
      command is (Restart(_) | TfReset(_))
    } else {
      slot is Some(_) && !(command is TfReset(_))
    }) &&
    @fs.realpath("/proc/1/exe") == "/init" else {
    return Unavailable
  }
  @router.with_change(Busy, unavailable=ControllerUnavailable, () => {
    with_firmware_lease(() => {
      guard @router.storage_allows(None) else { return StorageUnavailable }
      // The owner publishes the trial before removing its request. Check
      // the inbox first so a concurrent handoff cannot hide both records.
      guard !@router.wired.pending() && !@router.wireless.pending() else {
        return Conflict
      }
      let (deadline, settings) = @router.active_settings()
      guard address == Some(settings.lan) &&
        deadline == 0 &&
        !@router.restarting() &&
        (command is Confirm) == @router.trial_boot() else {
        return Conflict
      }
      // Only the owner of the change gate can end an operation. A rejected
      // concurrent request must never clear another operator's progress.
      let mut restarting = false
      defer (if !restarting { report(Idle) })
      match command {
        Restart(request) => {
          guard @router.restart_allowed(request) else { return Conflict }
          @router.restart()
          restarting = true
          report(Restarting)
          Restarting
        }
        TfReset(request) => {
          guard @router.restart_allowed(request) else { return Conflict }
          report(Resetting)
          stage_tf_reset()
          @router.restart()
          restarting = true
          Resetting
        }
        Reset => {
          report(Resetting)
          stage_reset("/state")
          @router.restart()
          restarting = true
          Resetting
        }
        Confirm => {
          guard slot is Some(System(active)) else { return Conflict }
          guard @metrics.uptime_seconds() <
            @model.SYSTEM_TRIAL_SECONDS.to_uint64() else {
            return Expired
          }
          report(Confirming)
          let disk = UpdateDisk::open("/dev/vda")
          defer disk.close()
          disk.record(Confirmed, active)
          record_saved()
          @router.publish(SystemConfirmed)
          Confirmed
        }
        Install(source, length~) => {
          guard slot is Some(current) else { return Unavailable }
          guard @router.update_radio_ready() else { return WirelessPending }
          let disk = UpdateDisk::open("/dev/vda")
          defer disk.close()
          report(Receiving)
          guard write_upgrade(length, source, disk, current, report)
            is Some(next) else {
            return Invalid
          }
          // Both paths publish a one-shot boot only after a durable, exact readback.
          guard @router.has_control() else { return ControllerUnavailable }
          guard @router.storage_allows(None) else { return StorageUnavailable }
          guard @router.update_radio_ready() else { return WirelessPending }
          disk.record(Trial, next)
          record_saved()
          @router.restart()
          restarting = true
          report(Restarting)
          Restarting
        }
      }
    })
  })
}

///|
/// Publish only durable reset intent. The boot owner ignores a partial
/// stage and retires the marker only after syncing all authorized removals.
async fn stage_reset(root : String) -> Unit {
  let directory = @fs.open(root, mode=ReadOnly)
  defer directory.close()
  let path = root + "/reset"
  let stage = path + ".tmp"
  @fs.remove(stage, allow_missing=true)
  @fs.write_text(
    stage,
    "yes",
    permission=0o600,
    create_mode=CreateNew,
    sync=Full,
  )
  @fs.rename(stage, path, replace=false)
  directory.sync()
}
