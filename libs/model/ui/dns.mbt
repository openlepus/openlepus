///|
#derive(Eq, Debug)
pub(all) enum DnsMetric {
  Queries
  LocalHits
  CacheHits
  CapacityRejections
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
    CapacityRejections,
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
    CapacityRejections
    | Forwarded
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
    CapacityRejections => "capacity-rejections"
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
) -> UInt64? {
  match self {
    Queries => Some(dns.queries)
    LocalHits => Some(dns.local_hits)
    CacheHits => Some(dns.cache_hits)
    CapacityRejections => dns.capacity_rejections
    Forwarded => Some(dns.forwarded)
    Timeouts => Some(dns.timeouts)
    Servfail => Some(dns.servfail)
    Refused => Some(dns.refused)
    OtherFailures => Some(dns.other_failures)
    AlternateAttempts => Some(dns.alternate_attempts)
    AlternateSuccesses => Some(dns.alternate_successes)
  }
}
