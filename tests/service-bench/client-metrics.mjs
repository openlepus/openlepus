import assert from "node:assert/strict";

// Replay the published trace, in send order. Use integer microseconds so
// subtraction at the deadline is exact even for fractional millisecond starts.
export function repairMetrics(probesMs, exitAcknowledgedMs, deadlineMs) {
  const us = ms => Math.round(ms * 1000);
  const exit = us(exitAcknowledgedMs);
  const probes = probesMs.map(([start,end],i) => {
    assert(Number.isFinite(start) && (end === null || (Number.isFinite(end) && end >= start)));
    assert(i === 0 || start >= probesMs[i-1][0], "expected send order");
    const valid = end !== null && us(end) - us(start) <= us(deadlineMs);
    return {start:us(start), end:end === null ? null : us(end), valid};
  });
  assert(probes[0].valid && probes[0].start < exit && probes[0].end <= exit, "missing healthy baseline");
  const good = probes.filter(p => p.valid);
  const noReply = probes.filter(p => p.end === null).length;
  const before = probes.findLastIndex(p => p.valid && p.start < exit);
  const after = probes.findIndex(p => p.valid && p.start >= exit);
  assert(after > before, "missing post-exit recovery");

  // Count every miss. Attribute only the uninterrupted run of misses
  // across the exit checkpoint to this repair. The first successful reply
  // to a new request can arrive before replies to older requests.
  const missed = after > before + 1;
  const back = Math.min(...good.filter(p => p.start >= exit).map(p => p.end));
  const last = Math.max(...good.filter(p => p.start < exit && p.end <= back).map(p => p.end));
  return {
    sent:probes.length, completed:good.length, late:probes.length - good.length - noReply, noReply,
    firstMissingToSuccessMs:missed ? (back - probes[before + 1].start) / 1000 : null,
    lastGoodToSuccessMs:missed ? (back - last) / 1000 : null,
    afterExitUntilSuccessMs:(back - exit) / 1000, probesMs,
  };
}

export const sustainedBatches = 20;

// A timeout is an observed failure. A boot without a capture supplies no
// evidence either way. Keep overload separate from routine percentiles.
export function clientChecks(boots, expectedBoots, mode) {
  assert(expectedBoots > 0 && boots.length <= expectedBoots);
  const measurementComplete = boots.length === expectedBoots && (mode !== "overload" ||
    boots.every(({load}) => load.sustained.length === sustainedBatches && load.recovered.length === 2));
  const verdict = failed => failed ? false : (measurementComplete || null);
  const controls = {};
  const phases = {single:boots.map(b=>b.single),burst:boots.map(b=>b.burst)};
  if (mode === "overload") {
    phases.boundary = boots.map(b=>b.load.boundary);
    phases.sustained = boots.flatMap(b=>b.load.sustained);
    phases.recovered = boots.flatMap(b=>b.load.recovered);
  }
  let missedHold = false, missedDeadline = false;
  for (const [phase,batches] of Object.entries(phases)) {
    controls[phase] = {};
    for (const name of ["local", "warm"]) {
      const rows = batches.map(b => b.control[name]);
      const ok = rows.filter(row => row.rcode === 0);
      const beforeRelease = ok.filter(row => row.beforeRelease).length;
      const noReply = rows.filter(row => row.timeout).length;
      const within500ms = ok.filter(row => row.us <= 500000).length;
      controls[phase][name] = {
        sent:rows.length, okBeforeRelease:beforeRelease, okAfterRelease:ok.length - beforeRelease,
        error:rows.length - ok.length - noReply, noReply, within500ms,
      };
      if (beforeRelease !== rows.length) missedHold = true;
      if (name === "local" && within500ms !== rows.length) missedDeadline = true;
    }
  }
  const claims = boots.map(boot => boot.claim);
  assert(claims.every(c => typeof c.occupiedOffered === "boolean"), "missing offer result");
  const occupied = {
    observed:claims.length, occupiedOffered:claims.filter(c => c.occupiedOffered).length,
    arps:claims.reduce((n,c) => n + c.arps, 0), echoes:claims.reduce((n,c) => n + c.echoes, 0),
    offerUs:claims.map(c => c.offerUs),
  };
  const report = {
    expectedBoots, measurementComplete, controls, occupied,
    checks:{
      bothControlsBeforeRelease:verdict(missedHold),
      localDnsWithin500ms:verdict(missedDeadline),
      avoidedOccupiedAddress:verdict(occupied.occupiedOffered > 0),
    },
  };
  if (mode === "overload") {
    report.load = {};
    for (const [phase,batches] of Object.entries(phases)) {
      const total = key => batches.reduce((n,b)=>n+b[key],0);
      const peak = key => batches.length ? Math.max(...batches.map(b=>b[key])) : null;
      report.load[phase] = {
        batches:batches.length,sent:total("sent"),ok:total("ok"),error:total("error"),
        servfail:batches.reduce((n,b)=>n+(b.failures[2]??0),0),
        late:total("late"),noReply:total("noReply"),forwarded:total("forwarded"),
        clientPeakIncludingControls:peak("clientPeakIncludingControls"),upstreamPeak:peak("upstreamPeak"),
        managementBeforeRelease:batches.filter(b=>b.management.ok && b.management.beforeRelease).length,
      };
    }
    const all = Object.values(phases).flat();
    report.checks.wiredManagement = verdict(all.some(b=>!b.management.ok || b.management.us>2000000));
    // Compare each hold against the selected profile's current policy.
    // Keep a complete capture even when the observed distribution differs.
    const profile = boots[0]?.profile;
    assert(boots.every(b=>b.profile===profile && ["split","dns","native"].includes(profile)));
    const matches = (sent,admitted) => b => b.sent===sent && b.ok===admitted && b.error===sent-admitted &&
      (b.failures[2]??0)===b.error && b.late===0 && b.noReply===0 &&
      b.forwarded===admitted && b.upstreamPeak===admitted;
    report.checks.singleMiss = verdict(!phases.single.every(matches(1,1)));
    report.checks.fullBoundary = verdict(![...phases.boundary,...phases.recovered].every(matches(32,32)));
    const matchesPolicy = matches(40,profile === "split" ? 40 : 32);
    report.checks.burstPolicy = verdict(!phases.burst.every(matchesPolicy));
    report.checks.sustainedPolicy = verdict(!phases.sustained.every(matchesPolicy));
    report.checks.allMissesRepliedWithin2s = verdict(all.some(b=>b.late>0 || b.noReply>0));
    if (profile !== "split") {
      const observed = (sample,expected) => sample?.capacity===expected && sample.servfail===0;
      report.checks.dashboardCounters = verdict(boots.some(({single,burst,load}) => {
        const rejected = [single,load.boundary,burst,...load.sustained]
          .reduce((n,row)=>n+(row.failures[2]??0),0);
        return !observed(load.counters,rejected) || load.recovered.length!==2 ||
          load.recovered.some(b=>!observed(b.reset,0) || !observed(b.counters,0));
      }));
    }
  }
  return report;
}
