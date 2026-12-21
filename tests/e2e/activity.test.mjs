import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { dnsCommand } from "./controller.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot, firmware } from "./router-lab.mjs";

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const steps = (source, id) => source.entries.filter(e => e.operation === id).map(e => e.kind);

// Observe exactly the subscription used by this page, including later connections.
// Never open a second subscription or retain a stream of private snapshots.
async function dashboard(t, port, locale) {
  const trace = {posts:[], watches:0, history:null, network:null, frames:0, largest:0, used:0, peak:0};
  let ready;
  const snapshot = new Promise(resolve => { ready = resolve; });
  trace.page = await admin(t, port, {locale, viewport:{width:390,height:844}, observePage(page) {
    page.on("request", req => {
      if (req.method() !== "POST") return;
      if (req.url().endsWith("/api/v1/events")) {
        if (req.postDataJSON().watch) trace.watches++;
      } else trace.posts.push(new URL(req.url()).pathname);
    });
    page.on("observation", feed => {
      feed.on("frame", ({payload}) => {
        const frame = JSON.parse(payload);
        if (frame.data?.["network.status"]) trace.network = frame.data["network.status"];
        const ram = frame.data?.["system.memory"];
        if (ram) {
          trace.used = (Number(ram.total_bytes) - Number(ram.available_bytes)) / 1024;
          trace.peak = Math.max(trace.peak, trace.used);
        }
        if (frame.type !== "history") return;
        trace.frames++;
        trace.largest = Math.max(trace.largest, Buffer.byteLength(payload));
        if (!frame.data) return;
        assert.equal(frame.revision, undefined);
        assert(!/history-private|short!|openlepus-client|10\.42\.|52:54:|origin\.test|\/run\/|password|ssid|trial_id/.test(payload),
          "private value in history");
        for (const source of Object.values(frame.data)) {
          if (!source) continue;
          assert(source.entries.length <= 32 && Buffer.byteLength(JSON.stringify(source)) <= 12288);
          assert.match(source.boot, uuid);
          assert.match(source.generation, uuid);
          for (const [i,row] of source.entries.entries()) {
            assert.equal(row.seq, source.evicted + i + 1);
            assert(row.count > 0 && BigInt(row.first) <= BigInt(row.last));
            if (row.operation) assert.match(row.operation, uuid);
          }
        }
        trace.history = frame.data;
        if (frame.data.manager && frame.data.network) ready();
      });
    });
  }});
  await trace.page.locator("#diagnostics summary").click();
  await snapshot;
  return trace;
}

async function submit(page, button, path) {
  const response = page.waitForResponse(r => r.url().endsWith("/api/v1/" + path));
  await page.locator("#" + button + ":enabled").click();
  const reply = await response;
  assert.equal(reply.status(), 202);
  const id = reply.headers()["x-openlepus-operation"];
  assert.match(id, uuid);
  return id;
}

test("activity follows real settings, rollback and LAN repair across manager restarts",
  {timeout:180000}, async t => {
  assert(!firmware, "Use the isolated Linux lab for fault injection");
  const dir = await mkdtemp("/tmp/openlepus-activity-");
  t.after(() => rm(dir,{recursive:true,force:true}));
  // No WAN peer. The client must obtain a lease and reach local HTTPS.
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]]);
  await router.expect(/^routing ready /);
  const port = await loopbackPort();
  const client = boot(t, dir, "client", [["lan","02:02"]], port);
  await client.expect(/^relay ready$/);
  const zh = await dashboard(t, port, "zh-CN");
  const en = await dashboard(t, port, "en-US");
  const page = zh.page;
  const repairs = view => BigInt(view.network.health.find(s => s.service === "LanDhcpDns").repairs);
  const initial = repairs(zh);
  const shown = (view, text) => view.page.locator("#activity-rows li").filter({hasText:text}).first().waitFor();
  const progress = text => page.locator("#wired-steps").filter({hasText:text}).waitFor();
  async function fault(name) {
    router.send("store-" + name);
    await router.expect(new RegExp("^init: store-" + name + "$"));
  }
  async function trial(last) {
    await page.locator("#set-last").fill(last);
    const id = await submit(page, "apply", "config");
    await router.expect(/^settings pending$/);
    await page.locator("#confirm:enabled").waitFor();
    await progress("试用已生效");
    return id;
  }
  // Adding memory starts a new selection. Its initial history can arrive
  // on either side of the snapshot and precedes the idle interval below.
  await Promise.all([
    page.waitForEvent("observation").then(feed => feed.waitForFrame({
      predicate: ({payload}) => JSON.parse(payload).type === "history",
    })),
    page.locator("#resources summary").click(),
  ]);
  await page.locator("#total[data-bytes]").waitFor();
  await page.locator("#wired-toggle").click();
  await en.page.locator("#wifi-toggle").click();
  const draft = en.page.locator("#wifi-ssid");
  await draft.fill("Unsubmitted");
  // Span a full file-liveness recheck with both readers open. A quiet
  // writer needs no heartbeat and should consume no history bandwidth.
  const idle = [zh.frames, en.frames];
  await delay(5500);
  assert.deepEqual([zh.frames, en.frames], idle);
  const idleKiB = zh.used;
  assert(idleKiB > 0);
  await fault("write");
  const start = performance.now();
  const activation = await trial("10.42.0.160");
  const activationMs = Math.round(performance.now() - start);
  const failed = await submit(page, "confirm", "confirm");
  await page.locator("#storage[data-wired=write_failed]").waitFor();
  await progress("保存失败");
  await shown(en, "Save failed");
  await en.page.locator("#wired-steps").filter({hasText:"Device activity"}).waitFor();
  assert(!(await page.locator("#wired-steps").textContent()).includes("设备操作"));
  await fault("sync");
  const retry = await submit(page, "confirm", "confirm");
  await page.locator("#storage[data-wired=sync_pending]").waitFor();
  await progress("尚未核实是否已写入存储");
  await shown(en, "Storage write unverified");
  assert(await page.locator("#confirm").isDisabled());
  assert(!steps(zh.history.network, retry).includes("Confirmed"));
  await fault("clear");
  await router.expect(/^settings committed$/);
  await progress("已确认并保存");
  await shown(en, "Confirmed and saved");
  assert.equal(new Set([activation, failed, retry]).size, 3);
  for (const {history:{manager,network}} of [zh,en]) {
    for (const id of [activation,failed,retry]) assert.deepEqual(steps(manager,id), ["Checking","Accepted"]);
    assert.deepEqual(steps(network,activation), ["Applying","TrialActive"]);
    assert.deepEqual(steps(network,failed), ["Saving","SaveFailed"]);
    assert.deepEqual(steps(network,retry), ["Saving","DurabilityUnknown","Confirmed"]);
  }
  assert(await draft.evaluate(el => el === document.activeElement && el.value === "Unsubmitted"));
  assert.deepEqual(en.posts, []);
  assert.deepEqual(zh.posts, ["/api/v1/config","/api/v1/confirm","/api/v1/confirm"]);

  // A rejected private setting never changes the radio. Two events per
  // request fill one writer while the network owner's window stays intact.
  const list = en.page.locator("#activity-rows");
  const offset = await list.evaluate(el => { el.scrollTop = 64; return el.scrollTop; });
  assert(offset > 0);
  await page.evaluate(async () => {
    for (let i = 0; i < 17; i++) {
      const response = await fetch("/api/v1/wireless", {
        method:"POST", headers:{"Content-Type":"application/json"},
        body:JSON.stringify({enabled:true,ssid:"history-private",password:"short!"}),
      });
      if (response.status !== 422) throw Error("expected a validation error");
    }
  });
  await en.page.locator("#activity-status").filter({hasText:/expired or are missing/}).waitFor();
  await page.locator("#activity-status").filter({hasText:/移出或缺失/}).waitFor();
  assert(en.history.manager.evicted > 0);
  assert.equal(await list.evaluate(el => el.scrollTop), offset);
  await en.page.locator("#activity-more").click();
  await shown(en, "Request rejected");
  assert.equal(await list.evaluate(el => el.scrollTop), 0);
  const largest = Math.max(zh.largest, en.largest);
  assert(largest > 0 && largest <= 2 * 12288 + 256);
  t.diagnostic(`Two readers, 5.5 s idle without history frames, largest frame ${largest} bytes, ` +
    `guest used ${idleKiB} KiB idle / ${zh.peak} KiB sampled peak, trial to visible step ${activationMs} ms`);
  const previous = zh.history;
  const abandoned = await trial("10.42.0.170");
  await Promise.all([page.context().browser().close(), en.page.context().browser().close()]);
  await router.expect(/^settings restored$/, 65000);
  const before = await dnsCommand(router, "dns-status");
  await dnsCommand(router, "stop-lan-dns");
  // The verification command is processed in the owner loop. A new PID
  // establishes process replacement independently of the history frames.
  let after;
  for (let i = 0; i < 30; i++) {
    after = await dnsCommand(router, "dns-status");
    if (Number(after.lan) > 1 && after.lan !== before.lan) break;
  }
  assert(Number(after.lan) > 1 && after.lan !== before.lan);
  router.send("restart");
  await router.expect(/^init: started pid=/);
  await router.expect(/^OpenLepus OS /);
  const reader = await dashboard(t, port, "en-US");
  for (const label of ["Previous settings restored","Service not running as expected","Attempting repair","Recovery verified"]) {
    await shown(reader,label);
  }
  const localized = await dashboard(t, port, "zh-CN");
  for (const label of ["已恢复之前的设置","未按预期运行","正在尝试修复","已核实恢复"]) {
    await shown(localized,label);
  }
  await localized.page.close();
  const {manager,network} = reader.history;
  assert.equal(network.generation, previous.network.generation);
  assert.notEqual(manager.generation, previous.manager.generation);
  assert.equal(network.boot, previous.network.boot);
  assert.deepEqual(steps(network,abandoned), ["Applying","TrialActive","RollingBack","RolledBack"]);
  assert.deepEqual(network.entries.filter(e =>
    Array.isArray(e.subject) && e.subject[0] === "Service" && e.subject[1] === "LanDhcpDns").map(e => e.kind),
    ["Missing","Repairing","Recovered"]);
  assert.equal(reader.network.deadline, 0);
  assert.equal(reader.network.settings.last, "10.42.0.160");
  assert.equal(repairs(reader), initial + 1n);
  const view = reader.page;
  assert(await view.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  router.send("pause-owner");
  await view.locator("#controller[data-state=stale]").waitFor();
  const disconnected = view.locator("#status[data-state=stale]").waitFor();
  router.send("restart");
  await disconnected;
  await view.locator("#status[data-state=fresh]").waitFor();
  await view.locator("#activity-status").filter({hasText:"New activity session"}).waitFor();
  await shown(reader,"Recovery verified");
  assert.equal(await view.locator("#activity-rows li").filter({hasText:"Recovery verified"}).count(), 1);
  assert.equal(reader.history.network.generation, network.generation);
  assert(reader.watches >= 2);
  assert.equal(await view.locator("#controller").getAttribute("data-state"), "stale");
  assert(await view.locator("#apply").isDisabled());
  assert.deepEqual(reader.posts, []);
  router.send("resume-owner");
  await view.locator("#controller[data-state=current]").waitFor({state:"attached"});
  await view.locator("#apply:enabled").waitFor({state:"attached"});
});
