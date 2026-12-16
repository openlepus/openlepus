import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { test } from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { counters, runFirmware, sizes } from "./rescue-guest.mjs";
import { boot } from "./router-lab.mjs";

// Only one point-to-point stream. Neither endpoint has a user network.
const profile = process.env.OPENLEPUS_PROBE_TARGET;
assert(["linux", "rescue", "direct", "recovery"].includes(profile));

async function client(t, dir, peer, {restart, media}) {
  const vm = boot(t, dir, "probe-client", [["lan", "03:02"]], undefined, {radios:0, probePeer:peer});
  try {
    await sample(t, vm, peer, media);
    if (restart) {
      await restart();
      vm.send("restart");
      await sample(t, vm, peer, media);
    }
  } finally {
    await vm.stop();
  }
}

async function sample(t, vm, peer, media) {
  const [idle] = await vm.expect(/^probe (?:idle |failed).*/);
  t.diagnostic(idle);
  assert(idle.startsWith("probe idle peer=" + peer + " "));
  const warm = counters(idle);
  if (media) {
    const [observed] = await vm.expect(/^probe (?:media=|failed).*/);
    assert.equal(observed, "probe media=" + media);
  }
  const [load] = await vm.expect(/^probe (?:load |failed).*/);
  t.diagnostic(load);
  assert(load.startsWith("probe load peer=" + peer + " runs=26 "));
  const obs = counters(load);
  if (peer !== "control") {
    for (const result of [warm, obs]) {
      assert(result.ack_ms < 2000 && result.timer_ms >= 175 && result.timer_ms < 2000);
    }
  } else {
    assert.equal(warm.ack_ms + warm.timer_ms + obs.ack_ms + obs.timer_ms, 0);
  }
  if (peer !== "linux") {
    assert(obs.http_ms < 3000 && obs.first_ms < 3000);
    assert(obs.heartbeat_ms >= 4000 && obs.heartbeat_ms < 10000);
  }
  const [result] = await vm.expect(/^probe (?:pass|failed).*/);
  assert.equal(result, "probe pass peer=" + peer);
}

async function runProbe(t, name, damaged, probe, measured) {
  return runFirmware(t, name, damaged ? "damaged" : null, async (dir, samples) => {
    await client(t, dir, probe ? "rescue" : "control", {media:damaged ? "damaged" : "missing"});
    if (!measured) {
      assert.equal(samples.length, 0);
      return;
    }
    // Wait for a fresh sample after the client has disappeared.
    const count = samples.length;
    for (let i = 0; i < 60 && samples.length === count; i++) await delay(100);
    assert(samples.length > count && count > 1, "firmware pump stalled");
    const [initial] = samples;
    const end = samples.at(-1);
    t.diagnostic(name + " idle " + JSON.stringify(initial));
    t.diagnostic(name + " " + JSON.stringify(end));
    assert.equal(initial.ms, 0);
    assert.equal(initial.requests + initial.timers, 0);
    assert(end.ms >= 10000);
    assert.equal(end.errors + end.alloc_errors, 0);
    assert.equal(end.udp_peak, Number(probe));
    assert.equal(end.udp_used, Number(probe));
    assert.equal(end.requests, probe ? 28 : 0);
    assert.equal(end.timers, end.requests);
    assert.equal(end.heap_live, initial.heap_live, "no retained request or stream");
    assert(end.heap_peak > 0 && end.heap_peak <= 65536);
    assert(end.lwip_peak > 0 && end.lwip_peak <= 65536);
    assert(end.tcp_peak > 0 && end.tcp_peak <= 24);
    return end;
  });
}

if (profile === "linux") {
  test("shared service on an isolated Linux worker", {timeout:90000}, async t => {
    const dir = await mkdtemp("/tmp/openlepus-probe-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    const server = boot(t, dir, "probe-server", [["lan", "03:01"]], undefined, {radios:0});
    await server.expect(/^probe server ready$/);
    await client(t, dir, "linux", {restart:async () => {
      server.send("restart");
      await server.expect(/^init: reaped pid=/);
      await server.expect(/^probe server ready$/);
    }});
  });
} else {
  test("shared service before Linux boot in " + profile, {timeout:240000}, async t => {
    const base = await sizes(t, profile);
    const probe = await sizes(t, profile + "-probe");
    for (const key of Object.keys(base)) assert(probe[key] - base[key] <= 4096, key);
    await sizes(t, profile + "-metrics");
    await sizes(t, profile + "-probe-metrics");
    // Cold boot each variant. Check both default and opt-in behavior
    // against the same HTTP workload, with missing and damaged media.
    await runProbe(t, profile, false, false, false);
    await runProbe(t, profile + "-probe", false, true, false);
    const control = await runProbe(t, profile + "-metrics", true, false, true);
    const active = await runProbe(t, profile + "-probe-metrics", true, true, true);
    assert(active.heap_peak - control.heap_peak <= 256, "tracked heap growth");
  });
}
