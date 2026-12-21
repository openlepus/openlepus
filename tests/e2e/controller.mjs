import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { traceSteps } from "./trace-steps.mjs";
import {
  admin, boot, connectLab, nativeDhcp, networkOnReload, secondAdmin, servicesProfile,
  subscriptionOnReload,
} from "./router-lab.mjs";

async function singleOwners(router) {
  router.send("owner-status");
  await router.expect(/^init: owner-status$/);
  const [counts] = await router.expect(/^owner: lan-dns=.*$/);
  assert.equal(counts, "owner: lan-dns=1 radio-dns=1 proxy=1 ap=1 station=1");
  await router.expect(/^owner: lan-dhcp=1 radio-dhcp=1$/);
}

export async function expectPost(page, path, body, expected, error) {
  const [status, code] = await page.evaluate(async ({path, body}) => {
    const response = await fetch("/api/v1/" + path, {
      method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(body),
      signal:AbortSignal.timeout(10000),
    });
    await response.arrayBuffer();
    return [response.status, response.headers.get("X-OpenLepus-Code")];
  }, {path, body});
  assert.equal(status, expected, path);
  if (error) assert.equal(code, error);
}

// A 202 acknowledges admission. The controller and live dashboard
// independently report when the candidate is active.
export async function startWiredTrial(page, router, settings) {
  await expectPost(page, "config", settings, 202);
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").waitFor();
}

export async function confirmWiredTrial(page, router) {
  const [response] = await Promise.all([
    page.waitForResponse(r => r.url().endsWith("/api/v1/confirm")),
    page.locator("#confirm:enabled").click(),
  ]);
  assert.equal(response.status(), 202);
  assert.equal(response.headers()["x-openlepus-code"], "saving");
  await router.expect(/^settings committed$/);
  await page.locator("#apply:enabled").waitFor({state:"attached"});
}

function ticket({deadline, trial_id}) {
  assert(deadline > 0);
  assert.match(trial_id, /^[0-9a-f-]{36}$/);
  return {deadline, trial_id};
}

// Match the real LAN peer and require an unexpired, readable lease.
export function clientLease(network) {
  assert.equal(network.leases.length, 1);
  const [lease] = network.leases;
  assert.equal(lease.mac, "52:54:00:00:02:02");
  assert.equal(lease.name, "openlepus-client");
  assert(BigInt(lease.expires) > BigInt(network.evidence.wired_dhcp_epoch));
  return lease.address;
}

async function rejectOld(page, previous, current) {
  assert.notEqual(previous.trial_id, current.trial_id);
  // Force a deadline collision as well as replaying the exact earlier request.
  for (const body of [previous, {...previous, deadline:current.deadline}, current.deadline]) {
    await expectPost(page, "confirm", body, 409, "trial_expired");
  }
  assert.deepEqual(ticket(await networkOnReload(page)), current);
}

export async function interruptedTrials(t) {
  const dir = await mkdtemp("/tmp/openlepus-interrupt-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const native = servicesProfile === "native";
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {linkControl:native});
  const {client, page:initial, translated} = await connectLab(t, dir, router);
  let page = initial;
  const port = Number(new URL(page.url()).port);
  const saved = {...(await networkOnReload(page)).settings, last:"10.42.0.160"};
  const next = {...saved, last:"10.42.0.170"};

  async function pending(settings) {
    await startWiredTrial(page, router, settings);
    const current = await networkOnReload(page);
    assert.deepEqual(current.settings, settings);
    return ticket(current);
  }
  // Keep serial commands in order, but sample the workers while the
  // browser reconnects. Both observations must fit the same live trial.
  async function workerPids() {
    const dhcp = await dnsCommand(router, "dhcp-status");
    const dns = await dnsCommand(router, "dns-status");
    return {dhcp, dns};
  }
  async function checkSaved() {
    const current = await networkOnReload(page);
    assert.equal(current.controller, "Current");
    assert.equal(current.deadline, 0);
    assert.equal(current.trial_id, undefined);
    assert.deepEqual(current.settings, saved);
    assert.equal(current.wired_request, undefined);
    await singleOwners(router);
    return current;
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
  const previous = await pending(saved);
  await confirmWiredTrial(page, router);
  const confirmed = await checkSaved();

  if (servicesProfile !== "combined") {
    // Expand the pool without invalidating the existing lease. The manager
    // must not restart either worker or reset the pending trial's deadline.
    const address = clientLease(confirmed);
    const original = await dnsCommand(router, "dhcp-status");
    await startWiredTrial(page, router, next);
    const [active, workers] = await Promise.all([networkOnReload(page), workerPids()]);
    assert.deepEqual(active.settings, next);
    const trial = ticket(active);
    const {dhcp} = workers;
    assert.notEqual(dhcp.lan, original.lan);
    assert.equal(dhcp.radio, original.radio);
    if (native) {
      await router.setLink("wan", false);
      router.send("wan-carrier");
      await router.expect(/^owner: wan carrier=0$/);
    }
    const lost = page.locator('#status[data-state="stale"]').waitFor();
    router.send("restart");
    await lost;
    await router.expect(/^init: started pid=/);
    await page.locator("#confirm:enabled").waitFor();
    const [resumed, current] = await Promise.all([networkOnReload(page), workerPids()]);
    assert.deepEqual(ticket(resumed), trial);
    assert.deepEqual(resumed.settings, next);
    assert.equal(clientLease(resumed), address);
    assert.deepEqual(current, workers);
    if (native) {
      // Replay once from the resumed dashboard. The rollback below must
      // still restore the saved value. Reboot coverage also forces an ID
      // mismatch with an identical deadline.
      assert.notEqual(previous.trial_id, trial.trial_id);
      await expectPost(page, "confirm", previous, 409, "trial_expired");
      assert(await page.locator("#confirm").isEnabled());
      await router.setLink("wan", true);
      router.send("wan-carrier");
      await router.expect(/^owner: wan carrier=1$/);
      t.diagnostic("LAN preserved the trial and refused stale confirmation after manager restart without WAN");
    }
    await client.live(translated);
    await router.expect(/^settings restored$/, 65000);
    await page.locator("#apply:enabled").waitFor({state:"attached"});
    assert.equal(clientLease(await checkSaved()), address);
    const restored = await dnsCommand(router, "dhcp-status");
    assert.notEqual(restored.lan, dhcp.lan);
    assert.equal(restored.radio, dhcp.radio);
    await client.live(translated);
    t.diagnostic("Manager restart preserved the trial and lease through pool rollback");
  }

  // Kill the controller with an unconsumed request still present and no
  // browser to take part in recovery. Do not replay it on the next start.
  router.send("hold-activation");
  await router.expect(/^init: hold-activation$/);
  await expectPost(page, "config", next, 202);
  await router.expect(/^owner: activation held$/);
  await page.close();
  await interrupt("activation");

  const queued = await pending(next);
  router.send("pause-owner");
  await router.expect(/^init: pause-owner pid=/);
  await expectPost(page, "confirm", queued, 202);
  await interrupt("queued confirmation");

  const replacing = await pending(next);
  await rejectOld(page, queued, replacing);
  router.send("store-sync");
  await router.expect(/^init: store-sync$/);
  await expectPost(page, "confirm", replacing, 202);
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
  await confirmWiredTrial(page, router);
  assert.deepEqual((await networkOnReload(page)).settings, next);
}

// PID evidence comes from the isolated verification guest only.
export async function dnsCommand(router, name, sample) {
  router.send(name);
  await router.expect(new RegExp("^init: " + name + "$"));
  if (name === "dns-status") {
    const [, lan, radio, proxy, ap, station] = await router.expect(
      /^owner: pids lan-dns=(\d+) radio-dns=(\d+) proxy=(\d+) ap=(\d+) station=(\d+)$/,
    );
    return {lan, radio, proxy, ap, station};
  }
  if (name === "dhcp-status") {
    const [, lan, radio] = await router.expect(/^owner: pids lan-dhcp=(\d+) radio-dhcp=(\d+)$/);
    const [, dns, dhcp, at] = await router.expect(
      /^owner: lan-pss-kib dns=(\d+|unknown) dhcp=(\d+|shared|unknown) at=(\d+)$/,
    );
    if (sample) {
      const shared = servicesProfile === "combined";
      assert(Number(dns) > 0 && (shared ? dhcp === "shared" : Number(dhcp) > 0));
      const total = Number(dns) + (shared ? 0 : Number(dhcp));
      sample.diagnostic(servicesProfile + " LAN provider PSS at first verified lease and DNS readiness" +
        " (uptime " + at + " s, KiB) DNS=" + dns + " DHCP=" + dhcp + " total=" + total);
    }
    return {lan, radio};
  }
  await router.expect(new RegExp("^owner: " + name + "$"));
}

function healthOf(network, service) {
  return network.health?.find(s => s.service === service);
}

const nativeDns = ["dns", "native"].includes(servicesProfile);

function verifyDnsReport(net, lan, radio) {
  // No worker identity, lease names, questions or resolver addresses.
  const counts = ["queries", "cache_hits", "local_hits", "capacity_rejections", "forwarded", "timeouts", "servfail",
    "refused", "other_failures", "alternate_attempts", "alternate_successes"];
  const fields = ["at", "readiness", "local_only", "has_resolver", "upstream", "upstream_at", ...counts];
  const {wired, wireless} = net.dns;
  // Hiding the PID must withdraw the old report immediately. A paused
  // worker may still have fresh counters until its last report expires.
  for (const [sample, expected, localOnly] of [[wired,lan,false],[wireless,radio,true]]) {
    if (expected === "Unknown" || expected === "Disabled") {
      assert.equal(sample, undefined);
      continue;
    }
    if (!sample && expected === "TimedOut") continue;
    assert.equal(sample.readiness, expected);
    assert.equal(sample.local_only, localOnly);
    assert.equal(sample.has_resolver, !localOnly); // Static WAN, even during an outage.
    assert(Object.keys(sample).every(key => fields.includes(key)));
    for (const name of counts) assert.match(sample[name], /^\d+$/, name);
    const age = BigInt(net.evidence.sampled_at) - BigInt(sample.at);
    assert(age >= 0n && age < 6n);
    if (localOnly) {
      assert.equal(sample.capacity_rejections, "0");
      assert.equal(sample.upstream, undefined);
      assert.equal(sample.upstream_at, undefined);
    }
  }
}

// Optional observations must not mask the original timeout or assertion.
function counters(...fields) {
  return fields.every(n => typeof n === "string" && /^\d{1,15}$/.test(n)) ? fields.map(Number) : [];
}

// Only report the known condition, guest check time (seconds) and repair count.
function traceHealth(mark, net) {
  for (const [role, service] of [["lan", "LanDhcpDns"], ["radio", "WirelessDhcpDns"]]) {
    const item = Array.isArray(net.health) ? net.health.find(s => s?.service === service) : undefined;
    const known = ["Ready", "Disabled", "Drifted", "TimedOut", "Unknown"];
    if (!known.includes(item?.condition)) mark(role + "-missing");
    else mark(role + "-" + item.condition.toLowerCase(), ...counters(item.at, item.repairs));
  }
}

async function observeDns(mark, page, lan = "Ready", radio = "Ready") {
  mark("dns-reload");
  const {feed, data} = await subscriptionOnReload(page);
  const after = BigInt(data["network.status"].evidence.sampled_at);
  mark("dns-snapshot", ...counters(data["network.status"].evidence.sampled_at));
  traceHealth(mark, data["network.status"]);
  let seen = 0, latest;
  const {payload} = await feed.waitForFrame({
    timeout:45000,
    predicate({payload}) {
      const frame = JSON.parse(payload);
      const net = frame.data?.["network.status"];
      if (!net) return false;
      seen++;
      latest = frame;
      const current = (service, condition) => {
        const item = healthOf(net, service);
        return item?.condition === condition && BigInt(item.at) > after;
      };
      if (!current("LanDhcpDns", lan) || !current("WirelessDhcpDns", radio)) return false;
      // A replacement worker publishes its own counters independently of
      // the controller probe. Wait for both within the same frame budget.
      if (!nativeDns) return true;
      const ready = sample => sample?.readiness === "Ready" && BigInt(sample.at) > after;
      return (lan !== "Ready" || ready(net.dns?.wired)) &&
        (radio !== "Ready" || ready(net.dns?.wireless));
    },
  }).finally(() => {
    // Keep the last observation even on timeout, without evicting the stop ack.
    if (!latest) return;
    const net = latest.data["network.status"];
    mark("dns-frame", seen, ...counters(latest.revision, net.evidence?.sampled_at));
    traceHealth(mark, net);
  });
  const network = JSON.parse(payload).data["network.status"];
  mark("dns-observed", Number(network.controller === "Current"));
  assert.equal(network.controller, "Current");
  if (nativeDns) verifyDnsReport(network, lan, radio);
  for (const item of network.health) {
    assert.deepEqual(Object.keys(item).sort(), ["at","condition","repairs","service"]);
    assert.match(item.at, /^\d+$/);
    assert(BigInt(item.at) <= BigInt(network.evidence.sampled_at));
  }
  return network;
}

export async function serviceReadiness(t) {
  await traceSteps(t, "services", mark => observeServices(t, mark));
}

async function observeServices(t, mark) {
  const dir = await mkdtemp("/tmp/openlepus-health-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]]);
  const {upstream, client, page, translated} = await connectLab(t, dir, router);
  const en = await secondAdmin(page);
  mark("lab-ready");
  const observe = (lan, radio) => observeDns(mark, en, lan, radio);
  const baseline = await observe();
  if (nativeDns) {
    // connectLab waited for real requests to origin.test from both clients.
    for (const report of [baseline.dns.wired, baseline.dns.wireless]) {
      assert(BigInt(report.local_hits) > 0n && BigInt(report.queries) >= BigInt(report.local_hits));
    }
    t.diagnostic("Both subnets reported local DNS hits from their leased clients");
  }
  const address = clientLease(baseline);
  const initial = await dnsCommand(router, "dns-status");
  for (const pid of Object.values(initial)) assert(Number(pid) > 1);
  const leases = await dnsCommand(router, "dhcp-status", t);
  const pids = [initial.lan, initial.radio, leases.lan, leases.radio];
  assert(pids.every(pid => Number(pid) > 1));
  if (servicesProfile !== "combined") assert.equal(new Set(pids).size, 4);
  else assert.deepEqual(leases, {lan:initial.lan, radio:initial.radio});
  const count = (net, service) => BigInt(healthOf(net, service).repairs);
  function verify(net, repaired = []) {
    assert.deepEqual(net.settings, baseline.settings);
    assert.equal(clientLease(net), address);
    assert.equal(net.wireless.ssid, baseline.wireless.ssid);
    assert.deepEqual(net.storage, baseline.storage);
    for (const {service} of baseline.health) {
      const delta = BigInt(repaired.filter(name => name === service).length);
      const actual = count(net, service), expected = count(baseline, service) + delta;
      if (service === "LanDhcpDns") mark("lan-repairs", Number(expected), Number(actual));
      if (service === "WirelessDhcpDns") mark("radio-repairs", Number(expected), Number(actual));
      assert.equal(actual, expected, service);
    }
  }
  for (const [pause, resume, condition, zh, english] of [
    ["pause-lan-dns", "resume-lan-dns", "TimedOut", /有线 DNS 检查超时/, /wired DNS check timed out/],
    ["hide-lan-pid", "restore-lan-pid", "Unknown", /暂时无法确认有线 DHCP 和 DNS/, /Could not check Wired DHCP and DNS/],
  ]) {
    await dnsCommand(router, pause);
    mark(pause);
    verify(await observe(condition));
    await page.locator("#service-health").filter({hasText:zh}).waitFor();
    await en.locator("#service-health").filter({hasText:english}).waitFor();
    assert(await page.locator("#apply").isEnabled());
    await dnsCommand(router, resume);
    mark(resume);
    verify(await observe());
    assert.deepEqual(await dnsCommand(router, "dns-status"), initial);
    await client.live(translated);
    t.diagnostic(condition + " left the service running without a repair");
  }

  // Require a fresh check on each subnet after loss of the entire upstream.
  upstream.send("poweroff");
  await page.locator("#wan-link[data-state=down]").waitFor();
  mark("upstream-down");
  verify(await observe());
  assert.deepEqual(await dnsCommand(router, "dns-status"), initial);
  let before = initial;
  const repaired = [];
  async function stopWorker(role, service) {
    async function stop() {
      const command = "stop-" + role + "-" + service;
      mark(command);
      await dnsCommand(router, command);
      mark("stop-ack");
    }
    const leaseWorker = servicesProfile === "combined" ? "dns" : "dhcp";
    if (role !== "lan" || service !== leaseWorker) return stop();
    // A reload after the repair would always return a fresh snapshot. Keep
    // this feed open across the worker change, even for identical rows.
    const {feed} = await subscriptionOnReload(page);
    const [{payload}] = await Promise.all([
      feed.waitForFrame({
        timeout:45000,
        predicate:({payload}) => {
          const frame = JSON.parse(payload);
          if (frame.type !== "snapshot") return false;
          // Native startup publishes an unavailable table before restoring
          // disk state. Only a complete replacement counts as recovery.
          const state = frame.data["network.status"];
          const complete = state?.leases.length === 1 &&
            (!nativeDhcp || state.dhcp?.storage === "Ready");
          if (complete) mark("lease-snapshot", ...counters(frame.revision));
          return complete;
        },
      }),
      stop(),
    ]);
    const current = JSON.parse(payload).data["network.status"];
    assert.equal(clientLease(current), address);
    assert.deepEqual(Object.keys(current.leases[0]).sort(), ["address", "expires", "mac", "name"]);
    assert.deepEqual(current.settings, baseline.settings);
    assert.deepEqual(current.dhcp, baseline.dhcp);
    assert.equal(current.deadline, baseline.deadline);
    t.diagnostic("Existing subscription resynchronized the LAN lease during worker replacement");
  }
  for (const [role, service] of [["lan", "LanDhcpDns"], ["radio", "WirelessDhcpDns"]]) {
    await stopWorker(role, "dns");
    repaired.push(service);
    verify(await observe(), repaired);
    const after = await dnsCommand(router, "dns-status");
    mark("dns-pid", Number(Number(after[role]) > 1), Number(after[role] !== before[role]));
    assert(Number(after[role]) > 1);
    assert.notEqual(after[role], before[role]);
    assert.deepEqual(after, {...before, [role]:after[role]});
    if (servicesProfile !== "combined") {
      assert.deepEqual(await dnsCommand(router, "dhcp-status"), leases);
    }
    await singleOwners(router);
    before = after;
    t.diagnostic(service + " recovered independently during upstream loss");
  }
  // A healthy follow-up probe cannot count the same recovery twice.
  verify(await observe(), repaired);
  if (servicesProfile !== "combined") {
    let previous = leases;
    for (const [role, service] of [["lan", "LanDhcpDns"], ["radio", "WirelessDhcpDns"]]) {
      await stopWorker(role, "dhcp");
      repaired.push(service);
      verify(await observe(), repaired);
      const current = await dnsCommand(router, "dhcp-status");
      mark("dhcp-pid", Number(Number(current[role]) > 1), Number(current[role] !== previous[role]));
      assert(Number(current[role]) > 1);
      assert.notEqual(current[role], previous[role]);
      assert.deepEqual(current, {...previous, [role]:current[role]});
      assert.deepEqual(await dnsCommand(router, "dns-status"), before);
      await singleOwners(router);
      previous = current;
      t.diagnostic(role + " DHCP replaced independently with DNS ready and LAN lease intact");
    }
  }
  assert.equal(await page.locator("#service-health").textContent(), "");
  mark("radio-disable");
  await expectPost(page, "wireless", {enabled:false, ssid:baseline.wireless.ssid, password:""}, 202);
  await page.locator("#wifi-confirm:enabled").click();
  await page.locator("#wifi-result").filter({hasText:"无线设置已保存"}).waitFor();
  const disabled = await observe("Ready", "Disabled");
  assert.equal(disabled.wireless.enabled, false);
  assert.equal(await en.locator("#service-health").textContent(), "");

  // A service lost while the AP is off stays off. Enabling the radio again
  // needs DHCP before the station can finish joining the confirmed network.
  await stopWorker("radio", "dns");
  const off = await observe("Ready", "Disabled");
  assert.equal(count(off, "WirelessDhcpDns"), count(disabled, "WirelessDhcpDns"));
  assert.equal((await dnsCommand(router, "dns-status")).radio, "0");
  mark("radio-enable");
  await expectPost(page, "wireless", {enabled:true, ssid:baseline.wireless.ssid, password:""}, 202);
  await page.locator("#wifi-confirm:enabled").click({timeout:40000});
  await router.expect(/^station DHCP ready$/);
  mark("station-ready");
  await page.locator("#wifi-result").filter({hasText:"无线设置已保存"}).waitFor();
  const enabled = await observe();
  assert.equal(enabled.wireless.stations.length, 1);
  assert.deepEqual(enabled.settings, baseline.settings);
  assert.equal(count(enabled, "WirelessDhcpDns"), count(off, "WirelessDhcpDns"));
  await singleOwners(router);
}
