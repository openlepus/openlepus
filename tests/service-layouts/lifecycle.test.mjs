import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { loopbackPort } from "../e2e/loopback.mjs";
import {
  admin, boot, networkOnReload, secondAdmin, wiredServices,
} from "../e2e/router-lab.mjs";
import { interrupt, manifest, sameRoles, snapshot } from "./roles.mjs";

const layout = process.env.OPENLEPUS_LAYOUT;
assert(["separate","family"].includes(layout));
const plan = manifest(layout);
const wired = {wan:"eth1", lan:"eth0", layout};
const translated = /^probe source=192\.0\.2\.2 destination=203\.0\.113\.80$/;

for (const cpus of [1, 2]) {
  test(layout + " service isolation and trial recovery on " + cpus + " vCPU", {timeout:180000}, async t => {
    const dir = await mkdtemp("/tmp/openlepus-layout-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    let withoutManager = false;
    const probes = [];
    const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {
      wired, cpus,
      onLine(line) {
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
    t.diagnostic("ready " + JSON.stringify(initial));

    router.send("duplicate-owner");
    const [, pid] = await router.expect(/^MC1 duplicate pid=(\d+)$/);
    await router.expect(new RegExp("^init: reaped pid=" + pid + " status=64$"));
    sameRoles(initial, await snapshot(router, plan));

    let current = initial;
    for (const role of ["dhcp", "dns"]) {
      current = await interrupt(t, router, plan, current, role);
      await client.live(translated);
      const status = await networkOnReload(en);
      assert.equal(status.controller, "Current");
      assert.deepEqual(status.settings, original.settings);
      assert.deepEqual(status.health.map(s => s.service).sort(), wiredServices);
    }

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
    current = await interrupt(t, router, plan, current, "manager");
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
    sameRoles(current, await snapshot(router, plan));
    t.diagnostic("original trial deadline preserved and settings restored");

    // A replacement waiting for backoff must not escape a reboot.
    router.send("kill-dns");
    await router.expect(/^MC1 reaped role=dns pid=\d+$/);
    router.send("reboot");
    await router.expect(["manager", "network"].map(name =>
      new RegExp("^init: reaped pid=" + current.children[name].pid + " status=")));
    await router.expect(/^init: reboot$/);
    await router.expect([/^init: ready pid=1$/, /^MC1 ready$/, /^routing ready /]);
    const warm = await snapshot(router, plan);
    t.diagnostic("reboot " + JSON.stringify(warm));
    client.send("renew-lan");
    await client.expect(/^init: renew-lan$/);
    await client.expect(/^lease=10\.42\.0\.1(?:[0-4]\d|50) mask=255\.255\.255\.0 gateway=10\.42\.0\.1 /);
    await client.live(translated);
    assert.deepEqual((await networkOnReload(page)).settings, original.settings);
  });
}
