import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { admin, boot, connectLab, localizedError, networkOnReload } from "./router-lab.mjs";

async function singleOwners(router) {
  router.send("owner-status");
  await router.expect(/^init: owner-status$/);
  const [counts] = await router.expect(/^owner: lan-dns=.*$/);
  assert.equal(counts, "owner: lan-dns=1 radio-dns=1 proxy=1 ap=1 station=1");
}

async function accepted(page, path, body) {
  const status = await page.evaluate(async ({path, body}) => {
    const response = await fetch("/api/v1/" + path, {
      method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(body),
    });
    return response.status;
  }, {path, body});
  assert.equal(status, 202, path);
}

function ticket({deadline, trial_id}) {
  assert(deadline > 0);
  assert.match(trial_id, /^[0-9a-f-]{36}$/);
  return {deadline, trial_id};
}

async function rejectOld(page, previous, current) {
  assert.notEqual(previous.trial_id, current.trial_id);
  // Force a deadline collision as well as replaying the exact earlier request.
  for (const body of [previous, {...previous, deadline:current.deadline}, current.deadline]) {
    await localizedError(page, "confirm", body, 409, "trial_expired", "zh-CN", "本次试用已失效");
  }
  assert.deepEqual(ticket(await networkOnReload(page)), current);
}

export async function interruptedTrials(t) {
  const dir = await mkdtemp("/tmp/openlepus-interrupt-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]]);
  const {client, page:initial, translated} = await connectLab(t, dir, router);
  let page = initial;
  const port = Number(new URL(page.url()).port);
  const saved = {...(await networkOnReload(page)).settings, last:"10.42.0.160"};
  const next = {...saved, last:"10.42.0.170"};

  async function pending(settings) {
    await accepted(page, "config", settings);
    await router.expect(/^settings pending$/);
    await page.locator("#confirm:enabled").waitFor();
    const current = await networkOnReload(page);
    assert.deepEqual(current.settings, settings);
    return ticket(current);
  }
  async function confirm() {
    await page.locator("#confirm:enabled").click();
    await router.expect(/^settings committed$/);
    await page.locator("#apply:enabled").waitFor({state:"attached"});
  }
  async function checkSaved() {
    const current = await networkOnReload(page);
    assert.equal(current.controller, "Current");
    assert.equal(current.deadline, 0);
    assert.equal(current.trial_id, undefined);
    assert.deepEqual(current.settings, saved);
    assert.equal(current.wired_request, undefined);
    await singleOwners(router);
  }
  async function interrupt(phase, clear = false) {
    const start = performance.now();
    router.send("kill-owner");
    const [, pid] = await router.expect(/^init: kill-owner pid=(\d+)$/);
    await router.expect(new RegExp("^init: reaped pid=" + pid + " status=137$"));
    const [, replacement] = await router.expect(/^init: owner pid=(\d+)$/);
    assert.notEqual(pid, replacement);
    if (clear) {
      router.send("store-clear");
      await router.expect(/^init: store-clear$/);
    }
    await router.expect(/^routing ready /);
    // Ignore old probe lines buffered before the interruption.
    await client.live(translated);
    t.diagnostic(phase + " to new forwarded response " + Math.round(performance.now()-start) + " ms");
    await router.expect(/^station DHCP ready$/);
    if (page.isClosed()) page = await admin(t, port, {router});
    await page.locator("#apply:enabled").waitFor({state:"attached"});
    await checkSaved();
  }
  await pending(saved);
  await confirm();
  await checkSaved();

  // Kill the controller with an unconsumed request still present and no
  // browser to take part in recovery. Do not replay it on the next start.
  router.send("hold-activation");
  await router.expect(/^init: hold-activation$/);
  await accepted(page, "config", next);
  await router.expect(/^owner: activation held$/);
  await page.close();
  await interrupt("activation");

  const queued = await pending(next);
  router.send("pause-owner");
  await router.expect(/^init: pause-owner pid=/);
  await accepted(page, "confirm", queued);
  await interrupt("queued confirmation");

  const replacing = await pending(next);
  await rejectOld(page, queued, replacing);
  router.send("store-sync");
  await router.expect(/^init: store-sync$/);
  await accepted(page, "confirm", replacing);
  await page.locator("#storage[data-wired=sync_pending]").waitFor();
  await interrupt("replacement before directory sync", true);

  router.send("hold-rollback");
  await router.expect(/^init: hold-rollback$/);
  await pending(next);
  await router.expect(/^owner: rollback held$/, 65000);
  await interrupt("rollback");

  router.send("hold-radio");
  await router.expect(/^init: hold-radio$/);
  await router.expect(/^wireless unavailable$/);
  await router.expect(/^wireless unavailable$/);
  await client.live(translated);
  const degraded = await networkOnReload(page);
  assert.equal(degraded.controller, "Current");
  assert.equal(degraded.evidence.radio.state, "Unknown");
  assert(await page.locator("#apply").isEnabled());
  router.send("clear-radio");
  await router.expect(/^init: clear-radio$/);
  await router.expect(/^station DHCP ready$/);
  await checkSaved();

  const priorBoot = await pending(next);
  router.send("reboot");
  await router.expect(/init: ready pid=1/, 240000);
  await router.expect(/routing ready/);
  await client.live(translated);
  await router.expect(/^station DHCP ready$/);
  await page.locator("#apply:enabled").waitFor({state:"attached",timeout:60000});
  await checkSaved();
  const current = await pending(next);
  await rejectOld(page, priorBoot, current);
  await confirm();
  assert.deepEqual((await networkOnReload(page)).settings, next);
}
