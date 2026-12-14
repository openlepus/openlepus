///|
/// Shared response codes for Linux updates and the browser transfer adapter.
pub const UPDATE_INVALID = "update_invalid"

///|
pub const UPDATE_FAILED = "update_failed"

///|
pub const UPDATE_RESTARTING = "restarting"

///|
#derive(Eq, Debug)
pub(all) enum Transfer {
  Sending
  Waiting
  Verifying
  Writing
  Installed
  Repaired
  Restarting
  Denied
  Invalid
  WrongDisk
  Failed
  Interrupted
}

///|
pub fn Transfer::parse(code : String) -> Transfer {
  match code {
    "received" => Verifying
    "verified" => Writing
    "installed" => Installed
    "repaired" => Repaired
    UPDATE_RESTARTING => Restarting
    "denied" => Denied
    UPDATE_INVALID => Invalid
    "wrong_disk" => WrongDisk
    UPDATE_FAILED => Failed
    _ => Interrupted
  }
}
