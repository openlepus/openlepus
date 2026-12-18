import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { loopbackPort } from "../e2e/loopback.mjs";
import { renewLan } from "../e2e/uplink.mjs";
import {
  admin, boot, networkOnReload, secondAdmin, wiredServices,
} from "../e2e/router-lab.mjs";
import { interrupt, manifest, sameRoles, snapshot } from "./roles.mjs";

const layout = process.env.OPENLEPUS_LAYOUT;
const plan = manifest(layout);
const direct = plan.roles.dhcp.parent === "init";
const wired = {wan:"eth1", lan:"eth0", layout};
const translated = /^probe source=192\.0\.2\.2 destination=203\.0\.113\.80$/;

// A snapshot alone could miss a short-lived duplicate. Observe every PID 1
// launch and reap, including lines consumed while waiting for other events.
function workerLog() {
  const launches = [], active = new Map(), overlaps = [];
  function observe(line) {
    const start = line.match(/^init: worker role=(dhcp|dns)d subnet=lan generation=(\d+) pid=(\d+)$/);
    if (start) {
      const [, role, generation, pid] = start;
      if (active.has(role)) overlaps.push(line);
      active.set(role, Number(pid));
      launches.push([role, Number(generation), Number(pid)]);
    }
    const exit = line.match(/^init: reaped pid=(\d+) status=/);
    if (exit) {
      for (const [role, pid] of active) if (pid === Number(exit[1])) active.delete(role);
    }
  }
  function check({children}, generations = {}) {
    const expected = direct ? Object.entries(generations).map(([role, gen]) => [role, gen, children[role].pid]) : [];
    assert.deepEqual(overlaps, [], "a previous instance had not been reaped");
    assert.deepEqual(launches.splice(0).sort(), expected.sort(), "unexpected worker launches");
    for (const role of ["dhcp","dns"]) {
      assert.equal(active.get(role), direct ? children[role]?.pid : undefined);
    }
  }
  return {observe, check};
}

async function exerciseIntent(t, router, before, check) {
  async function action(verb, generation, retire) {
    const event = verb === "stale" ? "stale" : "intent";
    const lines = [new RegExp("^init: " + event + " role=dhcpd subnet=lan generation=" +
      generation + " enabled=" + (verb !== "disable") + "$")];
    if (retire) lines.push(new RegExp("^init: reaped pid=" + retire + " status="));
    router.send(verb + "-dhcp");
    await router.expect(lines, 10000);
  }
  let current = before;
  async function disabled() {
    const sample = await snapshot(router, plan, true);
    sameRoles(current, sample);
    check(sample);
    return sample;
  }
  async function replace(verb, generation) {
    await action(verb, generation, verb === "change" && current.children.dhcp.pid);
    const next = await snapshot(router, plan);
    sameRoles(current, next, ["dhcp"]);
    check(next, {dhcp:generation});
    current = next;
  }
  await action("disable", 2, current.children.dhcp.pid);
  await action("stale", 1);
  await disabled();
  await replace("enable", 3);
  await replace("change", 4);

  // Revoke generation 4 while its first (two-second) retry is pending.
  router.send("kill-dhcp");
  await router.expect(new RegExp("^MC1 reaped role=dhcp pid=" + current.children.dhcp.pid + "$"));
  await action("disable", 5);
  await action("stale", 4);
  const off = await disabled();
  const end = performance.now() + 12000;
  for (;;) {
    await delay(450);
    const later = await disabled();
    if (later.at - off.at >= 2000 && later.children.dns.progress > off.children.dns.progress) break;
    assert(performance.now() < end, "guest retry window and DNS progress not observed");
  }
  await replace("enable", 6);
  t.diagnostic("DHCP disable, stale intent, replacement and retry withdrawal preserved DNS");
  return current;
}

for (const cpus of [1, 2]) {
  test(layout + " service isolation and trial recovery on " + cpus + " vCPU", {timeout:180000}, async t => {
    const dir = await mkdtemp("/tmp/openlepus-layout-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    let withoutManager = false;
    const probes = [];
    const workers = workerLog();
    const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {
      wired, cpus,
      onLine(line) {
        workers.observe(line);
        if (/^MC1 reaped role=manager /.test(line)) withoutManager = true;
        if (/^init: started pid=/.test(line)) withoutManager = false;
      },
    });
    await router.expect([/^MC1 ready$/, /^routing ready wan=eth1 lan=eth0$/, /^trial windows wired=30$/]);
    const upstream = boot(t, dir, "upstream", [["wan","01:02"]], undefined, {uplink:true});
    const port = await loopbackPort();
    const client = boot(t, dir, "client", [["lan","02:02"]], port, {
      uplink:true,
      onLine(line) {
        if (withoutManager && line.startsWith("probe ")) probes.push(line);
      },
    });
    await upstream.expect(/^uplink ready 192\.0\.2\.1$/);
    await client.expect(/^relay ready$/);
    await client.live(translated);
    const page = await admin(t, port, {services:wiredServices, identity:"wired"});
    const en = await secondAdmin(page, "wired");
    const original = await networkOnReload(en);
    assert.equal(original.controller, "Current");
    assert.equal(original.deadline, 0);
    assert.deepEqual(original.health.map(s => s.service).sort(), wiredServices);
    const initial = await snapshot(router, plan);
    workers.check(initial, {dhcp:1, dns:1});
    t.diagnostic("ready " + JSON.stringify(initial));

    router.send("duplicate-owner");
    const [, pid] = await router.expect(/^MC1 duplicate pid=(\d+)$/);
    await router.expect(new RegExp("^init: reaped pid=" + pid + " status=64$"));
    sameRoles(initial, await snapshot(router, plan));

    let current = initial;
    for (const role of ["dhcp", "dns"]) {
      current = await interrupt(t, router, plan, current, role);
      workers.check(current, {[role]:1});
      await client.live(translated);
      const status = await networkOnReload(en);
      assert.equal(status.controller, "Current");
      assert.deepEqual(status.settings, original.settings);
      assert.deepEqual(status.health.map(s => s.service).sort(), wiredServices);
    }
    if (direct) current = await exerciseIntent(t, router, current, workers.check);

    // Change the pool without changing either endpoint of the live transfer.
    await page.locator("#wired-toggle").click();
    await page.locator("#set-first").fill("10.42.0.117");
    await page.locator("#apply:enabled").click();
    await router.expect(/^settings pending$/);
    await page.locator("#confirm:enabled").waitFor();
    const trial = await networkOnReload(en);
    assert.deepEqual(trial.settings, {...original.settings, first:"10.42.0.117"});
    assert.match(trial.trial_id, /^[0-9a-f-]{36}$/);
    assert(trial.deadline > 0);
    await client.live(translated);
    const pending = await snapshot(router, plan);
    sameRoles(current, pending, ["https"]);
    current = await interrupt(t, router, plan, pending, "manager");
    workers.check(current);
    assert(!withoutManager && probes.length > 0, "no forwarding observation while manager was down");
    for (const probe of probes) assert.match(probe, translated);
    t.diagnostic(probes.length + " translated replies between manager reap and next launch");
    await client.live(translated);
    for (const tab of [page, en]) {
      await tab.locator('#status[data-state="fresh"]').waitFor();
      const recovered = await networkOnReload(tab);
      assert.equal(recovered.trial_id, trial.trial_id);
      assert.equal(recovered.deadline, trial.deadline);
      assert.deepEqual(recovered.settings, trial.settings);
    }
    await router.expect(/^settings restored$/, 40000);
    await client.live(translated);
    await en.locator("#apply:enabled").waitFor({state:"attached"});
    const restored = await networkOnReload(en);
    assert.equal(restored.deadline, 0);
    assert.equal(restored.trial_id, undefined);
    assert.deepEqual(restored.settings, original.settings);
    const rolledBack = await snapshot(router, plan);
    sameRoles(current, rolledBack, ["https"]);
    current = rolledBack;
    t.diagnostic("original trial deadline preserved and settings restored");

    // A replacement waiting for backoff must not escape a reboot.
    router.send("kill-dns");
    await router.expect(new RegExp("^MC1 reaped role=dns pid=" + current.children.dns.pid + "$"));
    router.send("reboot");
    const retiring = direct ? ["manager","network","dhcp"] : ["manager","network"];
    await router.expect(retiring.map(name =>
      new RegExp("^init: reaped pid=" + current.children[name].pid + " status=")));
    await router.expect(/^init: reboot$/);
    await router.expect([/^init: ready pid=1$/, /^MC1 ready$/, /^routing ready /]);
    const warm = await snapshot(router, plan);
    workers.check(warm, {dhcp:1, dns:1});
    t.diagnostic("reboot " + JSON.stringify(warm));
    t.diagnostic("After reboot " + await renewLan(client));
    await client.live(translated);
    assert.deepEqual((await networkOnReload(page)).settings, original.settings);
  });
}
