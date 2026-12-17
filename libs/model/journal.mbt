///|
/// Each Linux process owns an independent sequence and generation.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum JournalWriter {
  Network
  Manager
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum EventSubject {
  Wired
  Wireless
  Service(NetworkService)
  Update
  SystemConfirm
  Restart
  Reset
}

///|
/// Facts, never commands or arbitrary descriptions. In particular, accepting
/// a request does not imply durable confirmation or successful recovery.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum EventKind {
  Checking
  Accepted
  Rejected
  Applying
  TrialActive
  Saving
  SaveFailed
  DurabilityUnknown
  Confirmed
  RollingBack
  RolledBack
  Missing
  Repairing
  Recovered
  Unknown
  Receiving
  Verifying
  Writing
  BootRecordSaved
  Failed
  Completed
  Restarting
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Severity {
  Info
  Warning
  Error
}

///|
pub fn EventKind::severity(self : EventKind) -> Severity {
  match self {
    SaveFailed | Failed => Error
    Missing | DurabilityUnknown | Unknown | Rejected | RollingBack => Warning
    Checking
    | Accepted
    | Applying
    | TrialActive
    | Saving
    | Confirmed
    | RolledBack
    | Repairing
    | Recovered
    | Receiving
    | Verifying
    | Writing
    | Completed
    | BootRecordSaved
    | Restarting => Info
  }
}

///|
/// Whole seconds of device uptime. A coalesced retry retains its sequence.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct JournalEntry {
  seq : Int32
  first : UInt64
  last : UInt64
  count : Int32
  subject : EventSubject
  kind : EventKind
  operation : String?
}

///|
pub const JOURNAL_CAPACITY = 32

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct JournalWindow {
  writer : JournalWriter
  boot : String
  generation : String
  entries : Array[JournalEntry]
  evicted : Int32
  dropped : Int32
  failures : Int32
  stale : Bool
}

///|
/// Anonymous kernel-generated UUIDs only. None of these identifiers grants
/// authority or names a client, trial token or persistent device identity.
pub fn journal_id_valid(id : String) -> Bool {
  guard id.length() == 36 else { return false }
  for i, ch in id.iter2() {
    if i is (8 | 13 | 18 | 23) {
      guard ch == '-' else { return false }
    } else {
      guard ch is ('0'..<='9' | 'a'..<='f') else { return false }
    }
  }
  true
}

///|
pub fn JournalWindow::valid(
  self : JournalWindow,
  writer : JournalWriter,
) -> Bool {
  guard self.writer == writer &&
    journal_id_valid(self.boot) &&
    journal_id_valid(self.generation) &&
    self.evicted >= 0 &&
    self.dropped >= 0 &&
    self.failures >= 0 &&
    self.entries.length() <= JOURNAL_CAPACITY &&
    self.evicted <= 2147483647 - self.entries.length() else {
    return false
  }
  let mut last = 0UL
  for i, row in self.entries {
    guard row.seq == self.evicted + i + 1 &&
      row.count > 0 &&
      row.first >= last &&
      row.last >= row.first else {
      return false
    }
    if row.operation is Some(id) && !journal_id_valid(id) {
      return false
    }
    last = row.last
  }
  true
}
