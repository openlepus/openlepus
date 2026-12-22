import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";
import { checkDevicePrograms } from "./device-archive.mjs";
import { client, openDhcp } from "./dhcp-client.mjs";
import { upstreamDhcp } from "./dhcp-upstream.mjs";
import { leaseLookups } from "./dns-wire.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot, networkOnReload, secondAdmin, wiredServices } from "./router-lab.mjs";
import { serviceLan } from "./service-client.mjs";
import { checkDeviceIdentity } from "./setup-card.mjs";

async function verifyRestartTrials(page, router, address) {
  const browser = page.context().browser();
  const anonymous = await browser.newContext({ignoreHTTPSErrors:true});
  try {
    const direct = await anonymous.request.get(new URL("/api/v1/service/restart", page.url()).href);
    assert.equal(direct.status(), 200);
    for (const name of ["links","addresses","routes","neighbors"]) {
      const result = await anonymous.request.get(new URL("/api/v1/network/" + name, page.url()).href);
      assert.equal(result.status(), 200);
    }
  } finally { await anonymous.close(); }
  async function snapshot(view) {
    return view.evaluate(async () => {
      const response = await fetch("/api/v1/service/restart", {cache:"no-store"});
      if (!response.ok) throw Error("restart snapshot unavailable");
      return response.json();
    });
  }
  const before = await snapshot(page);
  const stale = await page.evaluate(async value => {
    const response = await fetch("/api/v1/service/restart", {
      method:"POST", headers:{"Content-Type":"application/json"},
      body:JSON.stringify({owner:"stale-owner", target:"lan-dnsd", epoch:value}),
    });
    return response.status;
  }, before["lan-dnsd"]);
  assert.equal(stale, 409);
  assert.deepEqual(await snapshot(page), before);
  await page.locator("#diagnostics").evaluate(element => { element.open = true; });
  await page.locator("#service-restart-refresh").click();
  await page.locator("#service-restart-dns:enabled").click();
  await page.locator("#service-restart-confirm:enabled").click();
  await page.locator("#service-restart-feedback").filter({hasText:"服务已重启"}).waitFor();
  const dns = await snapshot(page);
  assert.equal(dns.owner, before.owner);
  assert.notEqual(dns["lan-dnsd"], before["lan-dnsd"]);
  assert.equal(dns["lan-dhcpd"], before["lan-dhcpd"]);
  // A second browser can still hold the previously reviewed generation. It
  // must not turn a replay into another restart after the first one succeeds.
  const replay = await page.evaluate(async previous => {
    const response = await fetch("/api/v1/service/restart", {
      method:"POST", headers:{"Content-Type":"application/json"},
      body:JSON.stringify({owner:previous.owner, target:"lan-dnsd", epoch:previous["lan-dnsd"]}),
    });
    return response.status;
  }, before);
  assert.equal(replay, 409);
  assert.deepEqual(await snapshot(page), dns);
  const english = await secondAdmin(page);
  await english.locator("#diagnostics").evaluate(element => { element.open = true; });
  await english.locator("#service-restart-refresh").click();
  await english.locator("#service-restart-dhcp:enabled").click();
  await english.locator("#service-restart-confirm:enabled").click();
  await english.locator("#service-restart-feedback").filter({hasText:"Service restarted."}).waitFor();
  const dhcp = await snapshot(english);
  assert.equal(dhcp["lan-dnsd"], dns["lan-dnsd"]);
  assert.notEqual(dhcp["lan-dhcpd"], dns["lan-dhcpd"]);
  assert.equal((await networkOnReload(english)).leases[0].address, address.join("."));
  assert(await english.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  // A previously reviewed request cannot interrupt a live settings trial.
  await page.locator("#wired-toggle").click();
  await page.locator("#set-last").fill("10.42.0.160");
  await page.locator("#apply").click();
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").waitFor();
  const trial = await networkOnReload(english);
  assert(trial.deadline > 0);
  const during = await snapshot(page);
  assert.equal(during["lan-dnsd"], null);
  assert.equal(during["lan-dhcpd"], null);
  const rejected = await page.evaluate(async previous => {
    const response = await fetch("/api/v1/service/restart", {
      method:"POST", headers:{"Content-Type":"application/json"},
      body:JSON.stringify({owner:previous.owner, target:"lan-dnsd", epoch:previous["lan-dnsd"]}),
    });
    return response.status;
  }, dhcp);
  assert.equal(rejected, 409);
  const afterRejected = await networkOnReload(english);
  assert.equal(afterRejected.deadline, trial.deadline);
  assert.equal(afterRejected.trial_id, trial.trial_id);
  await page.locator("#confirm:enabled").click();
  await router.expect(/^settings committed$/);
  assert.equal((await networkOnReload(english)).leases[0].address, address.join("."));

  // An unconfirmed change must still roll back on its original deadline
  // after an operator attempts to restart a worker during that trial.
  await page.locator("#apply:enabled").waitFor();
  const reviewed = await snapshot(page);
  assert(reviewed["lan-dnsd"] > 0);
  await page.locator("#set-last").fill("10.42.0.170");
  await page.locator("#apply").click();
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").waitFor();
  const pending = await networkOnReload(english);
  assert(pending.deadline > 0);
  const refused = await page.evaluate(async previous => {
    const response = await fetch("/api/v1/service/restart", {
      method:"POST", headers:{"Content-Type":"application/json"},
      body:JSON.stringify({owner:previous.owner, target:"lan-dnsd", epoch:previous["lan-dnsd"]}),
    });
    return response.status;
  }, reviewed);
  assert.equal(refused, 409);
  assert.equal((await networkOnReload(english)).deadline, pending.deadline);
  await router.expect(/^settings restored$/, 65000);
  const restored = await networkOnReload(english);
  assert.equal(restored.deadline, 0);
  assert.equal(restored.settings.last, "10.42.0.160");
  assert.equal(restored.leases[0].address, address.join("."));
  await english.close();
}

test("the standalone wired device serves DHCP, local names and HTTPS", {timeout:240000}, async t => {
  const image = buildPath("device/boot.cpio");
  assert.equal((await stat(image)).mode & 0o777, 0o600);
  const input = await readFile(image);
  const extracted = await mkdtemp("/tmp/openlepus-wired-init-");
  t.after(() => rm(extracted, {recursive:true, force:true}));
  await checkDevicePrograms(extracted, input, "device-init");
  const card = checkDeviceIdentity("device", input);

  // A socket-only link gives QEMU no opportunity to answer for the guest.
  const {path, scope, device, dir, wired} = await serviceLan(t, false, undefined, {embedded:true});
  const link = await openDhcp(t, path, scope);
  const peer = client(10);
  const {address} = await link.bind(peer, {hostname:"Desk"});
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);
  await link.quiet();
  await device.stop();

  // Reattach the same state disk on an isolated loopback-only HTTPS link.
  const port = await loopbackPort();
  const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port,
    {wired, reuseState:true, startup:true});
  await router.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  manager ready$/]);
  const page = await admin(t, port, {services:wiredServices, router, identity:"device", card});
  const network = await networkOnReload(page);
  assert.equal(network.controller, "Current");
  assert.equal(network.leases.length, 1);
  assert.equal(network.leases[0].address, address.join("."));
  assert.equal(network.leases[0].name, "Desk");

  await verifyRestartTrials(page, router, address);

  // The selected WAN server disappears after its offer. Confirm locally
  // and read back the LAN lease while the first transaction is unanswered.
  const upstream = await upstreamDhcp(t, dir + "/wan", {silentFirst:true, echo:true});
  if (!await page.locator("#set-dhcp").isVisible()) await page.locator("#wired-toggle").click();
  await page.locator("#set-dhcp").check();
  await page.locator("#apply:enabled").click();
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").click();
  await router.expect(/^settings committed$/);
  const waiting = await networkOnReload(page);
  assert.equal(waiting.controller, "Current");
  assert.equal(waiting.uplink.state, "Waiting");
  assert.equal(waiting.leases[0].address, address.join("."));
  assert.equal(upstream.acks, 0);
  await page.locator("#wan-ip").filter({hasText:"192.0.2.40/24"}).waitFor({timeout:80000});
  assert(upstream.unanswered >= 2 && upstream.unanswered <= 4);
  assert.notEqual(upstream.firstXid, upstream.replacementXid);
  assert(upstream.acks > 0);
  await page.locator("#wan-link[data-state=up]").waitFor();
  assert(upstream.gatewayEchoes > 0);
  const samples = await page.evaluate(async () => {
    const reports = {};
    for (const key of [
      "directory","uptime","statistics","memory","filesystems","interfaces","routes",
      "cmdline","kernel-summary","kmsg","kernel-summary?raw=1",
    ]) {
      const result = await fetch("/api/v1/diagnostics/proc/" + key);
      reports[key] = {
        status:result.status, cache:result.headers.get("cache-control"),
        value:result.ok ? await result.json() : null,
      };
    }
    return reports;
  });
  for (const key of ["cmdline","kmsg","kernel-summary?raw=1"]) {
    assert.equal(samples[key].status, 404);
    delete samples[key];
  }
  const kernel = samples["kernel-summary"];
  delete samples["kernel-summary"];
  assert.equal(kernel.status, 200);
  assert.equal(kernel.cache, "no-store");
  assert.equal(kernel.value[0], "Snapshot");
  const counts = kernel.value[1];
  assert.deepEqual(Object.keys(counts).sort(), ["io_errors","levels","link_down","link_up","oom","unknown"]);
  assert.equal(counts.levels.length, 8);
  const numbers = Object.values(counts).flat();
  assert(numbers.every(n => Number.isInteger(n) && n >= 0 && n <= 262144));
  assert(counts.levels.some(n => n > 0));
  for (const [key, sample] of Object.entries(samples)) {
    assert.equal(sample.status, 200, key);
    assert.equal(sample.cache, "no-store", key);
    assert.equal(sample.value[0], "Content", key);
    assert(sample.value[1].length > 0 && Buffer.byteLength(sample.value[1]) <= 65536, key);
    assert(!sample.value[1].includes(card.fingerprint), key);
  }
  assert.match(samples.memory.value[1], /^MemTotal:/m);
  assert.match(samples.interfaces.value[1], /eth0:/);
  assert.match(samples.routes.value[1], /^Iface/);
  assert(samples.directory.value[1].split("\n").length <= 256);
  await page.locator("#diagnostics summary").click();
  await page.locator("#proc-source").selectOption("memory");
  await page.locator("#proc-read").click();
  await page.locator("#proc-output").filter({hasText:"MemTotal:"}).waitFor();
  await page.locator("#proc-tail").check();
  assert.equal((await page.locator("#proc-output").textContent()).split("\n").length, 20);
  await page.locator("#diagnostics summary").click();
  const bound = await networkOnReload(page);
  assert.equal(bound.uplink.state, "Bound");
  assert.equal(bound.leases[0].address, address.join("."));
  const probes = await page.evaluate(async () => {
    const results = [];
    for (const request of [["Echo","192.0.2.2"], ["Resolve",{name:"desk.lan.test",ipv6:false}]]) {
      const response = await fetch("/api/v1/diagnostics/probe", {
        method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(request),
      });
      results.push({status:response.status, cache:response.headers.get("cache-control"), body:await response.json()});
    }
    return results;
  });
  for (const result of probes) {
    assert.equal(result.status, 200);
    assert.equal(result.cache, "no-store");
  }
  assert.equal(probes[0].body.outcome[0], "EchoReply");
  assert(BigInt(probes[0].body.outcome[1]) >= 0n);
  assert.equal(probes[1].body.outcome[0], "DnsAnswer");
  assert.equal(probes[1].body.outcome[1].rcode, 0);
  assert(probes[1].body.outcome[1].records.some(record =>
    record.owner === "desk.lan.test" && record.kind[0] === "A" && record.value === address.join(".")));
  const listeners = await page.evaluate(async () => {
    const res = await fetch("/api/v1/listeners", {cache:"no-store"});
    return {status:res.status, cache:res.headers.get("cache-control"), body:await res.json()};
  });
  assert.equal(listeners.status, 200);
  assert.equal(listeners.cache, "no-store");
  assert.equal(typeof listeners.body.ipv6_available, "boolean");
  for (const [protocol,port] of [["tcp",443],["udp",53]]) {
    assert(listeners.body.sockets.some(row => row.protocol === protocol && row.port === port),
      "expected a bound "+protocol+" port "+port);
  }
  // Compare the kernel view with the isolated upstream and the controller.
  const table = async name => page.evaluate(async name => {
    const res = await fetch("/api/v1/network/" + name, {cache:"no-store"});
    if (!res.ok || res.headers.get("cache-control") !== "no-store") throw Error(name + " unavailable");
    return (await res.json()).rows;
  }, name);
  const links = await table("links");
  const wan = links.find(([kind,row]) => kind === "Link" && row.name === "eth1");
  assert(wan && wan[1].index > 0);
  const index = wan[1].index;
  assert((await table("addresses")).some(([kind,row]) =>
    kind === "Address" && row.index === index && row.address + "/" + row.prefix === bound.wan.address));
  assert((await table("routes")).some(([kind,row]) =>
    kind === "Route" && row.output === index && row.prefix === 0 && row.gateway === "192.0.2.2"));
  assert((await table("neighbors")).some(([kind,row]) =>
    kind === "Neighbor" && row.index === index && row.address === "192.0.2.2" && row.mac === "52:54:00:22:11:01"));
  for (const suffix of ["?path=/tmp", "/tmp"]) {
    assert.equal(await page.evaluate(async suffix =>
      (await fetch("/api/v1/filesystems" + suffix)).status, suffix), 404);
  }
  const volumes = await page.evaluate(async () => {
    const res = await fetch("/api/v1/filesystems");
    return {status:res.status, cache:res.headers.get("cache-control"), body:await res.json()};
  });
  assert.equal(volumes.status, 200);
  assert.equal(volumes.cache, "no-store");
  assert.deepEqual(Object.keys(volumes.body).sort(), ["root", "state"]);
  assert(volumes.body.root);
  assert(BigInt(volumes.body.state.total_bytes) > 0n);
  assert(BigInt(volumes.body.state.free_bytes) >= BigInt(volumes.body.state.available_bytes));
  assert.equal(volumes.body.data, undefined, "no separate data mount on direct boot");

  const snapshot = await page.evaluate(async () => {
    const response = await fetch("/api/v1/processes", {cache:"no-store"});
    return {status:response.status, cache:response.headers.get("cache-control"), body:await response.json()};
  });
  assert.equal(snapshot.status, 200);
  assert.equal(snapshot.cache, "no-store");
  const rows = snapshot.body.processes;
  assert(rows.length > 0);
  for (const row of rows) {
    assert.deepEqual(Object.keys(row).sort(), ["name", "parent", "pid", "role", "rss_kib", "state"]);
    assert.match(row.pid, /^\d+$/);
    assert.match(row.parent, /^\d+$/);
    assert(!row.name.includes(card.fingerprint));
  }
  const find = role => rows.find(row => row.role === role);
  const manager = find("manager"), controller = find("network");
  assert(manager && controller, "independent manager and network processes");
  assert.equal(manager.parent, "1");
  assert.equal(controller.parent, "1");
  for (const role of ["httpd", "dhcpd", "dnsd"]) {
    assert.equal(find(role)?.parent, controller.pid, role + " parent");
  }
  assert(!rows.some(row => row.name === "lsh"), "default production runs without a shell");

  await page.locator("#diagnostics summary").click();
  await page.locator("#process-refresh").click();
  await page.getByText("进程快照，点击可刷新").waitFor();
  assert.match(await page.locator("#process-rows").innerText(), /manager/);
  const english = await secondAdmin(page);
  await english.locator("#diagnostics summary").click();
  await english.locator("#table-routes").click();
  await english.locator("#table-rows td").filter({hasText:"192.0.2.2"}).first().waitFor();
  await english.locator("#process-refresh").click();
  await english.getByText("Process snapshot. Select again to refresh").waitFor();
  assert.match(await english.locator("#process-rows").innerText(), /dnsd/);
  assert(await english.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "mobile page must not overflow");
  await english.close();
});
