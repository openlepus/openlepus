///|
#derive(Eq, Debug)
pub(all) enum DnsMetric {
  Queries
  LocalHits
  CacheHits
  Forwarded
  Timeouts
  Servfail
  Refused
  OtherFailures
  AlternateAttempts
  AlternateSuccesses
}

///|
pub fn dns_metrics() -> Array[DnsMetric] {
  [
    Queries,
    LocalHits,
    CacheHits,
    Forwarded,
    Timeouts,
    Servfail,
    Refused,
    OtherFailures,
    AlternateAttempts,
    AlternateSuccesses,
  ]
}

///|
/// A local-only worker never contacts a resolver.
pub fn DnsMetric::uses_upstream(self : DnsMetric) -> Bool {
  match self {
    Queries | LocalHits | CacheHits => false
    Forwarded
    | Timeouts
    | Servfail
    | Refused
    | OtherFailures
    | AlternateAttempts
    | AlternateSuccesses => true
  }
}

///|
fn DnsMetric::name(self : DnsMetric) -> String {
  match self {
    Queries => "queries"
    LocalHits => "local-hits"
    CacheHits => "cache-hits"
    Forwarded => "forwarded"
    Timeouts => "timeouts"
    Servfail => "servfail"
    Refused => "refused"
    OtherFailures => "other-failures"
    AlternateAttempts => "alternate-attempts"
    AlternateSuccesses => "alternate-successes"
  }
}

///|
pub fn DnsMetric::value(
  self : DnsMetric,
  dns : @model.DnsObservation,
) -> UInt64 {
  match self {
    Queries => dns.queries
    LocalHits => dns.local_hits
    CacheHits => dns.cache_hits
    Forwarded => dns.forwarded
    Timeouts => dns.timeouts
    Servfail => dns.servfail
    Refused => dns.refused
    OtherFailures => dns.other_failures
    AlternateAttempts => dns.alternate_attempts
    AlternateSuccesses => dns.alternate_successes
  }
}
