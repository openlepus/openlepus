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

// A timeout is an observed failure. A boot without a capture supplies no
// evidence either way. These checks cover only the two controls and the
// occupied OFFER, independently of routine percentiles and other budgets.
export function clientChecks(boots, expectedBoots) {
  assert(expectedBoots > 0 && boots.length <= expectedBoots);
  const measurementComplete = boots.length === expectedBoots;
  const verdict = failed => failed ? false : (measurementComplete || null);
  const controls = {};
  let missedHold = false, missedDeadline = false;
  for (const phase of ["single", "burst"]) {
    controls[phase] = {};
    for (const name of ["local", "warm"]) {
      const rows = boots.map(boot => boot[phase].control[name]);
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
  return {
    expectedBoots, measurementComplete, controls, occupied,
    checks:{
      bothControlsBeforeRelease:verdict(missedHold),
      localDnsWithin500ms:verdict(missedDeadline),
      avoidedOccupiedAddress:verdict(occupied.occupiedOffered > 0),
    },
  };
}
