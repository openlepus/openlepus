///|
test "DNS needs the active worker, a matching reload and two fresh reports" {
  let owner : Owner = { pid: 42, started: 7UL, }
  let reused = { ..owner, started: 9UL, }
  let f = @dns.Forwarder::new(Some("192.0.2.53"), 8, 1, 500L).unwrap()
  let report : DnsReport = { owner, at: 21UL, stats: f.stats(), }
  let check : DnsCheck = { owner, at: 20UL, generation: 1UL, readiness: Ready, }
  let sample = fn(r : DnsReport, c : DnsCheck, worker : Owner?, now : UInt64) {
    r.observation(c, worker, now, local_only=false)
  }
  let worker = Some(owner)
  let live = sample(report, check, worker, 25UL).unwrap()
  assert_eq(live.at, 20UL)
  assert_eq(live.readiness, Ready)
  assert_eq(live.queries, 0UL)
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
  assert_eq(aged.local_hits, 1UL)
  assert_eq(aged.queries, 2UL)
}
