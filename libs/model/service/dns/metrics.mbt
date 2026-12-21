///|
/// Only a completed live exchange updates the current upstream observation.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum UpstreamResult {
  Answer
  Timeout
  Servfail
  Refused
  OtherFailure
}

///|
/// Per-worker totals survive changes of resolver. The optional observation
/// is scoped to one generation. It carries monotonic time, never a question,
/// transport endpoint, client identifier or packet.
#derive(Eq, Debug, ToJson, FromJson)
pub struct Stats {
  generation : UInt64
  has_resolver : Bool
  queries : UInt64
  local_hits : UInt64
  cache_hits : UInt64
  capacity_rejections : UInt64
  forwarded : UInt64
  timeouts : UInt64
  servfail : UInt64
  refused : UInt64
  other_failures : UInt64
  alternate_attempts : UInt64
  alternate_successes : UInt64
  last_result : UpstreamResult?
  last_ms : Int64?
}

///|
fn Stats::initial(has_resolver : Bool) -> Stats {
  {
    generation: 1UL,
    has_resolver,
    queries: 0UL,
    local_hits: 0UL,
    cache_hits: 0UL,
    capacity_rejections: 0UL,
    forwarded: 0UL,
    timeouts: 0UL,
    servfail: 0UL,
    refused: 0UL,
    other_failures: 0UL,
    alternate_attempts: 0UL,
    alternate_successes: 0UL,
    last_result: None,
    last_ms: None,
  }
}

///|
/// Return an immutable snapshot. Reading does not renew the observation.
pub fn Forwarder::stats(self : Forwarder) -> Stats {
  self.totals
}

///|
/// Count one valid question handled without entering begin(). A local
/// policy error or a question without matching records is not a hit.
pub fn Forwarder::local_question(self : Forwarder, hit~ : Bool) -> Unit {
  let old = self.totals
  self.totals = {
    ..old,
    queries: old.queries + 1UL,
    local_hits: old.local_hits + (if hit { 1UL } else { 0UL }),
  }
}

///|
/// Count actual upstream results, including a failed primary followed by
/// success. Publish the latest observation only when a question completes.
fn Forwarder::observe(
  self : Forwarder,
  outcome : UpstreamResult,
  now : Int64,
  alternate~ : Bool,
  retry~ : Bool,
) -> Unit {
  let old = self.totals
  let totals = match outcome {
    Answer =>
      {
        ..old,
        forwarded: old.forwarded + 1UL,
        alternate_successes: old.alternate_successes +
        (if alternate { 1UL } else { 0UL }),
      }
    Timeout => { ..old, timeouts: old.timeouts + 1UL, }
    Servfail => { ..old, servfail: old.servfail + 1UL, }
    Refused => { ..old, refused: old.refused + 1UL, }
    OtherFailure => { ..old, other_failures: old.other_failures + 1UL, }
  }
  self.totals = if retry {
    { ..totals, alternate_attempts: old.alternate_attempts + 1UL, }
  } else {
    { ..totals, last_result: Some(outcome), last_ms: Some(now), }
  }
}
