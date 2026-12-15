///|
/// Public outcome for one settings record. No path, candidate or credential
/// crosses the controller boundary with this status.
#derive(Eq, Debug)
pub(all) enum StorageState {
  Ready
  WriteFailed
  SyncPending
  RestoreFailed
  Restored
  Unknown
}

///|
pub fn StorageState::code(self : StorageState) -> String {
  match self {
    Ready => "ready"
    WriteFailed => "write_failed"
    SyncPending => "sync_pending"
    RestoreFailed => "restore_failed"
    Restored => "restored"
    Unknown => "unknown"
  }
}

///|
pub impl @json.ToJson for StorageState with fn to_json(self) {
  Json::string(self.code())
}

///|
pub impl @json.FromJson for StorageState with fn from_json(json, path) {
  let code : String = @json.FromJson::from_json(json, path)
  for
    state in [
      StorageState::Ready,
      WriteFailed,
      SyncPending,
      RestoreFailed,
      Restored,
    ] {
    if state.code() == code {
      return state
    }
  }
  Unknown
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct StorageStatus {
  wired : StorageState
  wireless : StorageState
}

///|
/// A rejected replacement leaves only that trial eligible for reconfirmation.
/// The owner still checks the original deadline.
///
/// ```mbt check
/// test {
///   let state : @model.StorageStatus = { wired: WriteFailed, wireless: Ready, }
///   assert_false(state.allows(None))
///   assert_true(state.allows(Some(Wired)))
/// }
/// ```
pub fn StorageStatus::allows(
  self : StorageStatus,
  confirm : NetworkKind?,
) -> Bool {
  fn permits(state : StorageState, kind : NetworkKind) -> Bool {
    match state {
      Ready | Restored => true
      WriteFailed => confirm == Some(kind)
      SyncPending | RestoreFailed | Unknown => false
    }
  }
  permits(self.wired, Wired) && permits(self.wireless, Wireless)
}
