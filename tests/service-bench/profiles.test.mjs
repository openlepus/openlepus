import assert from "node:assert/strict";
import test from "node:test";
import { profiles, verify } from "./profiles.mjs";
import { summary } from "./summary.mjs";

const pool = "10.42.0.150";
const sample = (exe, pid, flags = 0, parent = 1) => ({
  exe, pid, parent, flags, born: pid + 1, pss_kib: 10, main_vcs: 1, ticks: 1, argv_bytes: 40, last: 150
});
const combined = sample("/usr/sbin/dnsmasq", 9, 3);
const dhcp = sample("/usr/sbin/dnsmasq", 8, 5);
const dns = sample("/usr/sbin/dnsmasq", 9, 2);
const nativeDhcp = sample("/usr/sbin/lepus-dhcpd", 8, 1, 3);
const nativeDns = sample("/usr/sbin/lepus-dnsd", 9, 2, 3);

function snapshot(...workers) {
  return {
    mem: {available_kib: 123}, sys: {hz: 100},
    pidfiles: {dhcp: workers.length === 1 ? 0 : 8, dns: 9, https: 5},
    processes: [
      sample("/init", 1), sample("/x3", 2), sample("/network", 3),
      sample("/router", 5, 8, 3), sample("/router", 4), ...structuredClone(workers)
    ]
  };
}

test("count each provider PID once, including two dnsmasq roles sharing one executable", () => {
  const sets = {
    A: [combined], B: [dhcp, dns], C: [nativeDhcp, dns], D: [dhcp, nativeDns], E: [nativeDhcp, nativeDns]
  };
  for (const [letter, workers] of Object.entries(sets)) {
    const frame = snapshot(...workers);
    verify(frame, profiles[letter], pool);
    assert.equal(frame.serviceCount, 4 + workers.length);
    assert.equal(frame.servicePssKiB, 10 * frame.serviceCount);
    assert.deepEqual(frame.processes.map(p => p.role).filter(Boolean),
        letter === "A" ? ["combined"] : ["dhcp", "dns"]);
  }
});

test("reject an absent, duplicate, stale or mismatched worker and incomplete samples", () => {
  for (const edit of [
    f => f.processes.splice(3, 1),
    f => f.processes.push(sample("/router", 6, 8, 3)),
    f => f.processes.push(sample("/usr/sbin/nginx", 6)),
    f => f.pidfiles.https = 4,
    f => f.processes[3].flags = 0,
    f => f.processes[3].parent = 1,
    f => f.processes[4].parent = 3,
    f => f.processes[3].pss_kib = 0,
    f => f.processes.pop(),
    f => f.processes.push({...nativeDns, pid: 10}),
    f => f.pidfiles.dns = 8,
    f => f.pidfiles.dhcp = 10,
    f => f.processes.at(-1).parent = 1,
    f => f.processes.at(-1).pss_kib = 0,
    f => f.processes.at(-1).flags = 1,
    f => f.processes.at(-2).last = 160,
    f => f.processes.at(-2).pid = 9,
    f => f.processes.at(-2).exe = dhcp.exe
  ]) {
    const frame = snapshot(nativeDhcp, nativeDns);
    edit(frame);
    assert.throws(() => verify(frame, "native", pool), assert.AssertionError);
  }
});

test("managed idle windows normalize CPU per minute without inventing trials", () => {
  const meta = {
    mode: "counted", workload: "managed", windowSec: 10, cpus: 1, confirmations: 0,
    packages: {dns: {root: {}, gzip: {}, binaries: []}}
  };
  const frames = [0, 1].map(i => {
    const frame = snapshot(dhcp, nativeDns);
    frame.sys.at_us = i * 10000000;
    frame.files = {};
    frame.processes[3].ticks += i;
    frame.processes[3].pss_kib = 20;
    frame.processes.at(-1).ticks += i * 2;
    verify(frame, "dns", pool);
    return frame;
  });
  const report = summary(meta, [{profile: "dns", frames, samples: [], loops: [[0, 10000, 42, 10100]], updates: 7}]);
  assert(report.includes("DNS CPU (ms/min) | median 120"));
  assert(report.includes("Manager CPU (ms/min) | median 0"));
  assert(report.includes("Manager PSS (KiB) | median 10"));
  assert(report.includes("HTTPS CPU (ms/min) | median 60"));
  assert(report.includes("HTTPS PSS (KiB) | median 20"));
  assert(report.includes("Service PSS (KiB) | median 70"));
  assert(report.includes("Provider PSS (KiB) | median 20"));
  assert(report.includes("Network frames | median 7"));
  assert(!report.includes("trial delivery"));
});
