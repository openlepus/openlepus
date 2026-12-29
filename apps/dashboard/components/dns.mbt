///|
/// Keep decimal text intact until Intl formats the counter for the page locale.
pub(all) enum DnsCounter {
  Count(String)
  NotReported
  Hidden
}

///|
pub fn DnsCounter::text(
  self : DnsCounter,
  format~ : (String) -> String,
  missing~ : String,
) -> String {
  match self {
    Count(decimal) => format(decimal)
    NotReported => missing
    Hidden => ""
  }
}

///|
/// A panel may have both a local and an upstream observation. Prefer the
/// local failure when both are down. Never infer availability from counts.
pub fn dns_warning(
  summary : String,
  primary~ : String?,
  upstream~ : String? = None,
) -> Unit {
  panel_warning(summary, primary.unwrap_or(upstream.unwrap_or("")))
}
