import assert from "node:assert/strict";
import { appendFile, mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { boot, direct, efiFirmware, routerCpus } from "./router-lab.mjs";
import { ForwardingTrace, stages } from "./forwarding-trace.mjs";
import { forwardingSummary } from "./forwarding-summary.mjs";
import { manifest, snapshot } from "../service-layouts/roles.mjs";

const count = Number(process.env.OPENLEPUS_BOOT_RUNS ?? 1);
assert(Number.isInteger(count) && count >= 1 && count <= 100, "OPENLEPUS_BOOT_RUNS must be 1 to 100");
const path = direct ? "Direct EFI" : efiFirmware ? "EFI" : "Direct Linux";
const emulator = process.env.OPENLEPUS_TEST_EMULATOR;
const layout = process.env.OPENLEPUS_LAYOUT;
const profile = [path, layout, routerCpus + " vCPU", emulator].filter(Boolean).join(" · ");

async function measure(t, dir, rows) {
  const forwarding = new ForwardingTrace();
  const upstream = boot(t, dir, "upstream", [["wan","01:02"]], undefined, {forwarding});
  const client = boot(t, dir, "client", [["lan","02:02"]], undefined, {forwarding});
  await Promise.all([
    upstream.expect(/^forwarding upstream ready$/),
    client.expect([/^forwarding client ready$/, /^forwarding down 1$/]),
  ]);
  const wired = layout ? {layout, wan:"eth1", lan:"eth0"} : undefined;
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {forwarding, wired});
  async function sample() {
    const {phase, times} = forwarding;
    rows.push({phase, times});
    try {
      // Only the live serial observer records evidence. A buffered line can
      // wake the reader but cannot satisfy the next boot's measurement.
      const ready = [/^routing ready /];
      if (layout) ready.push(/^OpenLepus OS  http:\/\/127\.0\.0\.1:8787\/$/);
      await router.expect(ready);
      const deadline = performance.now() + 10000;
      // Start the reboot with a working path, even if a subsequent request
      // timed out while we were waiting for the other wired services.
      while (!forwarding.connected) {
        const left = deadline - performance.now();
        assert(left > 0, "missing a fresh forwarding round trip");
        await client.expect(/^forwarding up /, left);
      }
      for (const [name, ...before] of stages(path)) {
        assert(times.has(name), phase + " missing " + name);
        // Check dependencies on one serial stream only. The independent
        // client can report success ahead of the router's log line.
        if (name !== "forwarded") {
          for (const step of before) {
            assert(times.get(step) <= times.get(name), phase + " " + name + " preceded " + step);
          }
        }
      }
      if (layout) {
        const sample = await snapshot(router, manifest(layout));
        t.diagnostic(phase + " roles " + JSON.stringify(sample));
      }
    } finally {
      t.diagnostic(phase + " ms " + JSON.stringify(Object.fromEntries(times)));
    }
  }
  await sample();
  router.send("reboot");
  await sample();
}

test("first wired NAT round trip on cold boot and reboot · " + profile, async t => {
  const rows = [];
  for (let run = 1; run <= count; run++) {
    const dir = await mkdtemp("/tmp/openlepus-forwarding-");
    try {
      await t.test("run " + run, t => measure(t, dir, rows));
    } finally {
      await rm(dir, {recursive:true, force:true});
    }
    if (rows.length !== run * 2 || !rows.at(-1).times.has("forwarded")) break;
  }
  const summary = forwardingSummary(path, rows, profile);
  t.diagnostic(summary);
  if (process.env.GITHUB_STEP_SUMMARY) await appendFile(process.env.GITHUB_STEP_SUMMARY, summary);
});
