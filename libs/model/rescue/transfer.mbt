///|
/// Shared response codes for Linux updates and the browser transfer adapter.
pub const UPDATE_INVALID = "update_invalid"

///|
pub const UPDATE_FAILED = "update_failed"

///|
pub const UPDATE_RESTARTING = "restarting"

///|
/// Only a completed installation or repair may restart the device. A
/// verification acknowledgement alone does not imply activation succeeded.
#derive(Eq, Debug)
pub(all) enum Completion {
  Installed
  Repaired
  Invalid
  WrongDisk
  Failed
}

///|
pub fn Operation::completion(
  self : Operation,
  code : Int32,
) -> Completion where {
  proof_ensure: result => {
    match result {
      Installed =>
        match self {
          Install => code == 0
          Repair => false
        }
      Repaired =>
        match self {
          Install => false
          Repair => code == 0
        }
      Invalid => code == 2
      WrongDisk => code == 3 || code == 4
      Failed => code != 0 && code != 2 && code != 3 && code != 4
    }
  },
} {
  if code == 0 {
    match self {
      Install => Installed
      Repair => Repaired
    }
  } else if code == 2 {
    Invalid
  } else if code == 3 || code == 4 {
    WrongDisk
  } else {
    Failed
  }
}

///|
pub fn Completion::stage(self : Completion) -> Stage {
  match self {
    Installed | Repaired => Restarting
    Invalid => Rejected
    WrongDisk => WrongDisk
    Failed => Failed
  }
}

///|
pub fn Completion::line(self : Completion) -> Bytes {
  match self {
    Installed => b"installed\n"
    Repaired => b"repaired\n"
    Invalid => b"update_invalid\n"
    WrongDisk => b"wrong_disk\n"
    Failed => b"update_failed\n"
  }
}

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
