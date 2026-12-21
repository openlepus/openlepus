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

test("the standalone wired device serves DHCP, local names and HTTPS", {timeout:120000}, async t => {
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
  const bound = await networkOnReload(page);
  assert.equal(bound.uplink.state, "Bound");
  assert.equal(bound.leases[0].address, address.join("."));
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
  const volumes = await page.evaluate(async () => {
    const res = await fetch("/api/v1/filesystems");
    return {status:res.status, cache:res.headers.get("cache-control"), body:await res.json()};
  });
  assert.equal(volumes.status, 200);
  assert.equal(volumes.cache, "no-store");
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
    assert(!row.name.includes(card.password));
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
  const english = await secondAdmin(page, "device");
  await english.locator("#diagnostics summary").click();
  await english.locator("#process-refresh").click();
  await english.getByText("Process snapshot. Select again to refresh").waitFor();
  assert.match(await english.locator("#process-rows").innerText(), /dnsd/);
  assert(await english.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "mobile page must not overflow");
  await english.close();
});
