///|
/// Boot state 0 blocks startup, 1 must select recovery, 2 is a bounded
/// trial, 3 runs a confirmed image. Only state 1 can mutate the selector
/// during startup. Missing or stale receipts both count as unconfirmed.
pub fn trial_state(
  verified : Bool,
  receipt : Bool,
  armed : Bool,
) -> Int32 where {
  proof_ensure: state => state >= 0 && state <= 3,
  proof_ensure: state => (state == 0) == !verified,
  proof_ensure: state => (state == 1) == (verified && !receipt && !armed),
  proof_ensure: state => (state == 2) == (verified && !receipt && armed),
  proof_ensure: state => (state == 3) == (verified && receipt),
  proof_ensure: state => state < 2 || (verified && (receipt || armed)),
} {
  if !verified {
    0
  } else if receipt {
    3
  } else if armed {
    2
  } else {
    1
  }
}

///|
/// Deadline is exclusive, measured from arming in monotonic microseconds.
/// A successful request admits a commit, it does not prove persistence.
pub fn trial_accept(
  state : Int32,
  explicit : Bool,
  elapsed : Int64,
) -> Bool where {
  proof_ensure: allowed => {
    allowed == (state == 2 && explicit && elapsed >= 0L && elapsed < 300000000L)
  },
} {
  if elapsed < 0L || elapsed >= 300000000L {
    false
  } else {
    state == 2 && explicit
  }
}

///|
/// Recovery is selected until the user commits. A failed commit must
/// restore recovery and never acknowledge the request.
pub fn trial_confirmed(
  state : Int32,
  accepted : Bool,
  selected : Bool,
  persisted : Bool,
) -> Bool where {
  proof_ensure: confirmed => {
    confirmed == (state == 2 && accepted && selected && persisted)
  },
} {
  state == 2 && accepted && selected && persisted
}

///|
/// Only direct, authenticated writes can reach the guarded output.
pub fn power_allowed(
  state : Int32,
  op : Int32,
  authenticated : Bool,
) -> Bool where {
  proof_ensure: ok => {
    ok == (state == 2 && authenticated && (op == 5 || op == 6))
  },
} {
  state == 2 && authenticated && (op == 5 || op == 6)
}

///|
/// At five failures the caller starts the cooldown and clears the counter.
pub fn pin_failures(
  previous : Int32,
  valid : Bool,
) -> Int32 where {
  proof_ensure: n => n >= 0 && n <= 5,
  proof_ensure: n => (n == 0) == valid,
  proof_ensure: n => (n == 5) == (!valid && (previous >= 4 || previous < 0)),
  proof_ensure: n => valid || previous < 0 || previous >= 4 || n == previous + 1,
} {
  if valid {
    0
  } else if previous < 0 || previous >= 4 {
    5
  } else {
    previous + 1
  }
}
