///|
/// Outcome of the latest upstream exchange, independent of the local probe.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum UpstreamResult {
  Answer
  Timeout
  Servfail
  Refused
  OtherFailure
}

///|
/// Times are whole seconds since boot. A local check never refreshes the
/// last upstream result. Counters cover this worker's lifetime only.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct DnsObservation {
  /// The older of the local check and the worker report.
  at : UInt64
  readiness : Condition
  local_only : Bool
  has_resolver : Bool
  upstream : UpstreamResult?
  upstream_at : UInt64?
  queries : UInt64
  cache_hits : UInt64
  local_hits : UInt64
  /// Misses rejected at the upstream limit. None means no measurement.
  capacity_rejections : UInt64?
  /// Successful upstream resolutions.
  forwarded : UInt64
  timeouts : UInt64
  servfail : UInt64
  refused : UInt64
  other_failures : UInt64
  alternate_attempts : UInt64
  alternate_successes : UInt64
}

///|
/// A missing observation is distinct from a worker with zero queries.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct DnsStatus {
  wired : DnsObservation?
  wireless : DnsObservation?
}
