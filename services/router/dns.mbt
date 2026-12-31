///|
/// Worker counters and the controller's probe have distinct writers.
/// Neither file alone is evidence of a live, acknowledged resolver.
#derive(ToJson, FromJson)
priv struct DnsReport {
  owner : Owner
  at : UInt64
  stats : @dns.Stats
}

///|
#derive(ToJson, FromJson)
priv struct DnsCheck {
  owner : Owner
  generation : UInt64
  readiness : @model.Condition
  at : UInt64
}

///|
fn State::dns_reports(self : State, subnet : @service.Subnet) -> String {
  match subnet {
    Lan => self.root + "/dns/lan"
    Radio => self.root + "/dns/radio"
  }
}

///|
/// Match the DNS request clock and the controller's whole uptime seconds.
/// Linux boot time includes suspend, so sleeping cannot extend a lease.
fn dns_boot_seconds() -> UInt64 raise {
  (@linux.BootTime.milliseconds() / 1000L).reinterpret_as_uint64()
}

///|
/// A foreground DNS worker owns one subnet for its entire lifetime. Its
/// start time cannot change. Readers still check the live process on every
/// observation. Never cache another worker's identity or a failed write.
let last_dns_report : Ref[(@service.Subnet, DnsReport)?] = Ref(None)

///|
fn DnsReport::can_skip(
  self : DnsReport,
  stats : @dns.Stats,
  now : UInt64,
) -> Bool {
  // Refresh even identical counters halfway through the evidence lifetime.
  now >= self.at &&
  now - self.at < @model.EVIDENCE_LIFETIME_SECONDS / 2UL &&
  self.stats == stats
}

///|
async fn publish_stats(path : String, body : String) -> Unit {
  if !@linux.publish_runtime_report(path, body) {
    guard path.rev_split_once("/") is Some((dir, _)) else {
      fail("invalid report path")
    }
    @fs.mkdir(dir.to_owned(), permission=0o700, allow_existing=true)
    guard @linux.publish_runtime_report(path, body) else {
      fail("missing DNS report directory")
    }
  }
}

///|
pub async fn report_dns(subnet : @service.Subnet, stats : @dns.Stats) -> Unit {
  guard live.native_dns() else { return }
  let at = dns_boot_seconds()
  let owner = match last_dns_report.val {
    Some((scope, previous)) if scope == subnet &&
      previous.owner.pid == @linux.process_id() => {
      if previous.can_skip(stats, at) {
        return
      }
      previous.owner
    }
    _ => {
      guard owner_of(@fs.read_text("/proc/self/stat")) is Some(owner) else {
        return
      }
      owner
    }
  }
  let report : DnsReport = { owner, at, stats, }
  publish_stats(
    live.dns_reports(subnet) + ".stats",
    @json.to_json(report).stringify(),
  )
  last_dns_report.val = Some((subnet, report))
}

///|
/// The controller withdraws the old check before a reload and publishes
/// the new generation only after the worker ACK and local DNS probe.
pub async fn check_dns(
  subnet : @service.Subnet,
  result : (Int32, UInt64, @model.Condition)?,
) -> Unit {
  guard live.native_dns() else { return }
  let path = live.dns_reports(subnet) + ".check"
  try {
    guard result is Some((pid, generation, readiness)) &&
      owner_of(@fs.read_text("/proc/\{pid}/stat")) is Some(owner) &&
      owner.pid == pid else {
      @fs.remove(path, allow_missing=true)
      return
    }
    let check : DnsCheck = {
      owner,
      generation,
      readiness,
      at: @metrics.uptime_seconds(),
    }
    replace_report(path, @json.to_json(check).stringify())
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => ()
  }
}

///|
/// Both the worker and the controller use time since boot.
/// A cache hit, local answer or later snapshot cannot refresh upstream_at.
fn DnsReport::observation(
  self : DnsReport,
  check : DnsCheck,
  current : Owner?,
  now : UInt64,
  local_only~ : Bool,
) -> @model.DnsObservation? {
  let stats = self.stats
  guard current == Some(self.owner) &&
    self.owner == check.owner &&
    check.generation == stats.generation &&
    self.at <= now &&
    now - self.at < @model.EVIDENCE_LIFETIME_SECONDS &&
    check.at <= now &&
    now - check.at < @model.EVIDENCE_LIFETIME_SECONDS &&
    !(local_only && stats.has_resolver) else {
    return None
  }
  let (upstream, upstream_at) = if stats.has_resolver &&
    stats.last_result is Some(last) &&
    stats.last_ms is Some(ms) &&
    ms >= 0L {
    let completed = (ms / 1000L).reinterpret_as_uint64()
    if completed <= self.at &&
      now - completed < @model.EVIDENCE_LIFETIME_SECONDS {
      let result : @model.UpstreamResult = match last {
        Answer => Answer
        Timeout => Timeout
        Servfail => Servfail
        Refused => Refused
        OtherFailure => OtherFailure
      }
      (Some(result), Some(completed))
    } else {
      (None, None)
    }
  } else {
    (None, None)
  }
  Some({
    at: check.at.min(self.at),
    readiness: check.readiness,
    local_only,
    has_resolver: stats.has_resolver,
    upstream,
    upstream_at,
    queries: stats.queries,
    cache_hits: stats.cache_hits,
    local_hits: stats.local_hits,
    capacity_rejections: Some(stats.capacity_rejections),
    forwarded: stats.forwarded,
    timeouts: stats.timeouts,
    servfail: stats.servfail,
    refused: stats.refused,
    other_failures: stats.other_failures,
    alternate_attempts: stats.alternate_attempts,
    alternate_successes: stats.alternate_successes,
  })
}

///|
async fn State::read_dns(
  self : State,
  subnet : @service.Subnet,
) -> (DnsReport, DnsCheck, Owner?)? {
  try {
    let path = self.dns_reports(subnet)
    let report : DnsReport = @json.from_json(
      @json.parse(@fs.read_text(path + ".stats"), reject_duplicate_keys=true),
    )
    let pid = report.owner.pid
    let pidfile = match subnet {
      Lan => self.root + "/dns.pid"
      Radio => self.root + "/wlan.pid"
    }
    guard pid > 1 && @fs.read_text(pidfile).trim() == pid.to_string() else {
      return None
    }
    let current = owner_of(@fs.read_text("/proc/\{pid}/stat"))
    let check : DnsCheck = @json.from_json(
      @json.parse(@fs.read_text(path + ".check"), reject_duplicate_keys=true),
    )
    Some((report, check, current))
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}
