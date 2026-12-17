import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { accepted, clientLease, dnsCommand } from "./controller.mjs";
import { client, openDhcp, shareLan } from "./dhcp-client.mjs";
import { leaseLookups } from "./dns-wire.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot, firmware, networkOnReload, servicesProfile, wiredServices } from "./router-lab.mjs";

const ip = address => Buffer.from(address.split(".").map(Number));
const mac = peer => peer.mac.toString("hex").match(/../g).join(":");

test("native LAN restores confirmed reservations and lease DNS after reboot during a trial", {
  timeout:180000,
}, async t => {
  assert.equal(servicesProfile, "native");
  assert(!firmware && !process.env.LAB_TRACE);
  const dir = await mkdtemp("/tmp/openlepus-lan-reboot-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["switch","02:01"]], undefined, {radios:0});
  const owner = client(1,255), offline = client(2);
  await router.expect(/^init: ready pid=1$/);
  const disconnect = await shareLan(router, dir, owner.mac, offline.mac);
  await router.expect(/^routing ready wan=eth1 lan=eth0$/);
  const port = await loopbackPort();
  const relay = boot(t, dir, "client", [["lan","02:02"]], port);
  await relay.expect(/^relay ready$/);
  const page = await admin(t, port, {services:wiredServices});
  const initial = await networkOnReload(page);
  const leased = clientLease(initial);
  const entry = {mac:mac(owner), address:"10.42.0.151"};
  const saved = {...initial.settings, last:entry.address, reservations:[entry]};

  async function trial(settings) {
    await accepted(page, "config", settings);
    await router.expect(/^settings pending$/);
    await page.locator("#confirm:enabled").waitFor();
  }
  await trial(saved);
  await page.locator("#confirm:enabled").click();
  await router.expect(/^settings committed$/);
  await page.locator("#apply:enabled").waitFor({state:"attached"});

  // The relay can renew when its gateway goes down. Keep a second lease
  // offline across the reboot so only persisted evidence can restore it.
  const server = ip(saved.lan), fixed = ip(entry.address);
  const attach = () => openDhcp(t, dir + "/peer", {
    stopping:router.stopping,
    mac:Buffer.from("525400000201", "hex"), server, router:server, dns:server,
    first:ip(saved.first), last:fixed, mask:ip("255.255.255.0"), leaseSeconds:3600, durable:true,
  });
  const before = await attach();
  const {address} = await before.bind(offline, {requested:fixed, hostname:"Desk"});
  assert.notDeepEqual(address, fixed);
  assert.notDeepEqual(address, ip(leased));
  disconnect();

  // Remove the reservation and shrink the pool, then reboot before confirmation.
  await trial(initial.settings);
  const pending = await networkOnReload(page);
  assert.deepEqual(pending.settings, initial.settings);
  assert(pending.deadline > 0 && pending.trial_id);
  const disconnected = page.locator('#status[data-state="stale"]').waitFor();
  router.send("reboot");
  await disconnected;
  await router.expect(/^init: ready pid=1$/);
  await router.expect(/^routing ready wan=eth1 lan=eth0$/);
  await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
  const restored = await networkOnReload(page);
  assert.deepEqual(restored.settings, saved);
  assert.equal(restored.deadline, 0);
  assert.equal(restored.trial_id, undefined);
  assert.equal(restored.wired_request, undefined);
  assert.equal(restored.controller, "Current");
  assert.equal(restored.storage.wired, "ready");
  assert.equal(restored.dhcp.storage, "Ready");
  assert.equal(restored.dhcp.pool.bound, 2);
  assert.equal(restored.leases.find(row => row.name === "openlepus-client")?.address, leased);
  assert.equal(restored.leases.find(row => row.mac === mac(offline))?.address, address.join("."));

  router.send("owner-status");
  await router.expect(/^owner: lan-dns=1 radio-dns=0 proxy=1 ap=0 station=0$/);
  await router.expect(/^owner: lan-dhcp=1 radio-dhcp=0$/);
  const dns = await dnsCommand(router, "dns-status");
  const dhcp = await dnsCommand(router, "dhcp-status");
  assert(Number(dns.lan) > 1 && Number(dhcp.lan) > 1 && dns.lan !== dhcp.lan);

  const link = await attach();
  assert.deepEqual((await link.bind(owner, {hostname:"Printer"})).address, fixed);
  const {expect} = leaseLookups(link, owner, fixed);
  await expect("desk.lan.test", address);
  await expect("printer.lan.test", fixed);
});
