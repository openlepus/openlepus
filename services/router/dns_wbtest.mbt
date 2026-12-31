///|
async test "DNS worker time falls between the controller uptime samples" {
  let before = @metrics.uptime_seconds()
  let sampled_at = dns_boot_seconds()
  let after = @metrics.uptime_seconds()
  assert_true(before <= sampled_at && sampled_at <= after)
}

///|
test "DNS needs the active worker, a matching reload and two fresh reports" {
  let owner : Owner = { pid: 42, started: 7UL, }
  let reused = { ..owner, started: 9UL, }
  let f = @dns.Forwarder::new(Some("192.0.2.53"), 8, 1, 500L).unwrap()
  let report : DnsReport = { owner, at: 21UL, stats: f.stats(), }
  assert_true(report.can_skip(f.stats(), 22UL))
  assert_true(report.can_skip(f.stats(), 23UL))
  assert_false(report.can_skip(f.stats(), 24UL))
  assert_false(report.can_skip(f.stats(), 20UL))
  let check : DnsCheck = { owner, at: 20UL, generation: 1UL, readiness: Ready, }
  let sample = fn(r : DnsReport, c : DnsCheck, worker : Owner?, now : UInt64) {
    r.observation(c, worker, now, local_only=false)
  }
  let worker = Some(owner)
  let live = sample(report, check, worker, 25UL).unwrap()
  assert_eq(live.at, 20UL)
  assert_eq(live.readiness, Ready)
  assert_eq(live.queries, 0UL)
  assert_eq(live.capacity_rejections, Some(0UL))
  assert_eq(live.upstream, None)
  assert_eq(sample(report, check, None, 22UL), None)
  assert_eq(sample(report, check, Some(reused), 22UL), None)
  assert_eq(sample(report, { ..check, owner: reused, }, worker, 22UL), None)
  assert_eq(sample(report, check, worker, 26UL), None)
  assert_eq(sample(report, { ..check, at: 27UL, }, worker, 27UL), None)
  assert_eq(sample(report, check, worker, 20UL), None)
  assert_eq(sample(report, { ..check, at: 23UL, }, worker, 22UL), None)
  assert_eq(report.observation(check, worker, 22UL, local_only=true), None)
  f.replace(None)
  let reloaded = { ..report, stats: f.stats(), }
  assert_false(report.can_skip(reloaded.stats, 22UL))
  let updated = { ..check, generation: 2UL, }
  assert_eq(sample(reloaded, check, worker, 22UL), None)
  assert_eq(sample(report, updated, worker, 22UL), None)
  let offline = sample(reloaded, updated, worker, 22UL).unwrap()
  assert_eq(offline.readiness, Ready)
  assert_false(offline.has_resolver)
  assert_false(offline.local_only)
}

///|
test "local traffic cannot move the upstream clock across status publications" {
  let owner : Owner = { pid: 32, started: 4UL, }
  let check : DnsCheck = { owner, at: 13UL, generation: 1UL, readiness: Ready, }
  let f = @dns.Forwarder::new(Some("192.0.2.53"), 8, 1, 500L).unwrap()
  let packet = b"\x01\x02\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x07example\x03com\x00\x00\x01\x00\x01"
  guard @dns.parse(packet) is Ask(query) &&
    f.begin(query, false, 1, 10499L) is Send(attempt) else {
    fail("missing upstream attempt")
  }
  assert_true(f.begin(query, true, 2, 10500L) is Reply(_))
  ignore(f.timeout(attempt, 10999L))
  let read = fn(at : UInt64, now : UInt64) {
    let r : DnsReport = { owner, at, stats: f.stats(), }
    r.observation(check, Some(owner), now, local_only=false).unwrap()
  }
  assert_eq(read(12UL, 13UL).upstream, Some(Timeout))
  assert_eq(read(12UL, 13UL).upstream_at, Some(10UL))
  assert_eq(read(9UL, 13UL).upstream_at, None)
  f.local_question(hit=true)
  assert_eq(read(15UL, 15UL).upstream_at, Some(10UL))
  let aged = read(16UL, 16UL)
  assert_eq(aged.upstream, None)
  assert_eq(aged.upstream_at, None)
  assert_eq(aged.timeouts, 1UL)
  assert_eq(aged.capacity_rejections, Some(1UL))
  assert_eq(aged.servfail, 0UL)
  assert_eq(aged.local_hits, 1UL)
  assert_eq(aged.queries, 3UL)
}

///|
async test "periodic worker and controller reports avoid scans while lease changes still arrive" {
  let root = @fs.tmpdir(prefix="dns-reports")
  defer @fs.remove(root, recursive=true)
  let state = State(root, profile=Some("native"))
  let leases = state.path(Leases)
  @fs.write_text(leases, "")
  replace_report(state.dns_reports(Lan) + ".stats", "initial")
  let ping : @model.GatewayPing = {
    target: "192.0.2.1",
    result: Reply,
    at: 1UL,
  }
  let health : @model.ServiceStatus = {
    service: LanDhcpDns,
    condition: Ready,
    repairs: 0UL,
    at: Some(1UL),
  }
  state.checkpoint(1UL)
  state.publish(Gateway(ping))
  state.publish(Health(Wired, [health]))
  // Count visits to the ignored directory. The SDK may rescan all paths
  // without returning any events when an unrelated file is replaced.
  let mut scans = 0
  let watcher = @fs.Watcher(root, ignored_paths=path => {
    if path == "dns" {
      scans += 1
    }
    path != Record::Active.name() && !state.leases.relevant(path)
  })
  defer watcher.close()
  scans = 0
  for subnet in [@service.Lan, Radio] {
    for suffix in [".stats", ".check"] {
      let path = state.dns_reports(subnet) + suffix
      replace_report(path, "first")
      replace_report(path, "next")
      assert_eq(@fs.read_text(path), "next")
    }
  }
  for at in [2UL, 3UL, 4UL] {
    state.checkpoint(at)
    state.publish(Gateway({ ..ping, at, }))
    state.publish(Health(Wired, [{ ..health, at: Some(at), }]))
  }
  // Drain preceding notifications using the same in-place write as
  // dnsmasq. Replacing the table, by contrast, must scan the parent.
  @fs.write_text(leases, PEER + " *\n")
  let changes = @async.with_timeout(2000, () => watcher.wait())
  assert_true(changes.any(event => state.leases.affects(event)))
  assert_eq(scans, 0)
  // Control: each old publication location causes a scan without
  // contributing a lease event. Drain each batch with one in-place write.
  for i, old in ["network-progress", "link", "wired-health"] {
    scans = 0
    replace(root + "/" + old, "old")
    @fs.write_text(leases, i.to_string())
    let batch = @async.with_timeout(2000, () => watcher.wait())
    assert_eq(batch, [@fs.FsEvent::Modify("leases")])
    assert_true(scans > 0)
  }
  scans = 0
  replace(leases, "")
  let swaps = @async.with_timeout(2000, () => watcher.wait())
  assert_true(swaps.any(event => state.leases.affects(event)))
  assert_true(scans > 0)
}

///|
async test "only fresh reports recover controller evidence after directory loss" {
  let root = @fs.tmpdir(prefix="observations")
  defer @fs.remove(root, recursive=true)
  let owner = State(root)
  let now = @metrics.uptime_seconds()
  let ping : @model.GatewayPing = {
    target: "192.0.2.1",
    result: Reply,
    at: now,
  }
  let health : @model.ServiceStatus = {
    service: LanDhcpDns,
    condition: Ready,
    repairs: 0UL,
    at: Some(now),
  }
  owner.checkpoint(now)
  owner.publish(Gateway(ping))
  owner.publish(Health(Wired, [health]))
  for
    (record, old) in [
      (Record::Progress, "network-progress"),
      (Link, "link"),
      (WiredHealth, "wired-health"),
    ] {
    replace(root + "/" + old, @fs.read_text(owner.path(record)))
  }
  @fs.remove(root + "/observations", recursive=true)
  let reader = State(root)
  assert_eq(reader.controller(), None)
  assert_eq(reader.gateway(ping.target), None)
  assert_eq(reader.health(), None)
  let restarted = State(root)
  @async.with_task_group(group => {
    group.spawn_bg(() => restarted.checkpoint(@metrics.uptime_seconds()))
    group.spawn_bg(() => owner.publish(Gateway(ping)))
    group.spawn_bg(() => owner.publish(Health(Wired, [health])))
  })
  assert_eq(reader.controller(), Some(Current))
  assert_eq(reader.gateway(ping.target), Some(ping))
  assert_eq(reader.health(), Some([health]))
}

///|
async test "a missing DNS directory recovers with two fresh reports and the original PID file" {
  let root = @fs.tmpdir(prefix="dns-recovery")
  defer @fs.remove(root, recursive=true)
  let state = State(root, profile=Some("dns"))
  let owner = owner_of(@fs.read_text("/proc/self/stat")).unwrap()
  let f = @dns.Forwarder::new(None, 8, 1, 500L).unwrap()
  let report : DnsReport = { owner, at: 20UL, stats: f.stats(), }
  let check : DnsCheck = { owner, at: 20UL, generation: 1UL, readiness: Ready, }
  let stats = @json.to_json(report).stringify()
  let ready = @json.to_json(check).stringify()
  let pidfile = root + "/dns.pid"
  replace(pidfile, owner.pid.to_string())
  replace(root + "/wlan.pid", owner.pid.to_string())
  replace(pidfile + ".stats", stats)
  replace(pidfile + ".check", ready)
  assert_true(state.read_dns(Lan) is None)
  let path = state.dns_reports(Lan)
  publish_stats(path + ".stats", stats)
  @fs.remove(root + "/dns", recursive=true)
  replace_report(path + ".check", ready)
  assert_true(state.read_dns(Lan) is None)
  // A dead writer may have left a partial staging file behind.
  @fs.write_text(path + ".stats.tmp", "partial")
  publish_stats(path + ".stats", stats)
  assert_true(
    try {
      publish_stats(path + ".stats", "x".repeat(4097))
      false
    } catch {
      _ => true
    },
  )
  assert_eq(@fs.read_text(path + ".stats"), stats)
  let (published, probe, current) = State(root).read_dns(Lan).unwrap()
  assert_true(
    published.observation(probe, current, 21UL, local_only=false) is Some(_),
  )
  assert_true(state.read_dns(Radio) is None)
  // The worker and controller can both start before the directory exists.
  @fs.remove(root + "/dns", recursive=true)
  @async.with_task_group(group => {
    group.spawn_bg(() => publish_stats(path + ".stats", stats))
    group.spawn_bg(() => replace_report(path + ".check", ready))
  })
  assert_true(state.read_dns(Lan) is Some(_))
  replace(pidfile, "1")
  assert_true(state.read_dns(Lan) is None)
}

///|
test "snapshot replay across lost authority, failed save and worker replacement" {
  let old : Owner = { pid: 8, started: 2UL, }
  let replacement = { ..old, started: 3UL, }
  let forwarder = @dns.Forwarder::new(Some("192.0.2.53"), 1, 1, 10L).unwrap()
  let report : DnsReport = { owner: old, stats: forwarder.stats(), at: 24UL, }
  let check : DnsCheck = {
    owner: old,
    at: 23UL,
    generation: 1UL,
    readiness: Ready,
  }
  let trial = @service.Trial::settled(1).begin(2, deadline=25, trial_id="a")
  let pending = trial.complete(Incomplete)
  assert_eq(dns_scopes(true, Some(Current), pending.status().1, None).0, false)
  assert_eq(pending.decide(25, confirmed=true), Restore(1))
  let restored = pending.complete(Restored)
  assert_eq(dns_scopes(true, Some(Stale), restored.status().1, None).0, false)
  assert_true(dns_scopes(true, Some(Current), restored.status().1, None).0)
  // Read eligibility does not give a late report authority over a reused PID.
  assert_eq(
    report.observation(check, Some(replacement), 25UL, local_only=false),
    None,
  )
  let fresh = { ..report, owner: replacement, }
  assert_eq(
    fresh.observation(check, Some(replacement), 25UL, local_only=false),
    None,
  )
  let ready = { ..check, owner: replacement, }
  assert_true(
    fresh.observation(ready, Some(replacement), 25UL, local_only=false)
    is Some(_),
  )
}
