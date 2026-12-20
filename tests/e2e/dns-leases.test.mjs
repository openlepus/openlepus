import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { accepted, dnsCommand } from "./controller.mjs";
import { ACK, client, openDhcp, RELEASE, REQUEST, shareLan } from "./dhcp-client.mjs";
import { A, AAAA, answer, leaseLookups, query, rr } from "./dns-wire.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot, nativeDhcp, networkOnReload, servicesProfile, wiredServices } from "./router-lab.mjs";

// Wait for evidence from the replacement process, independent of any
// dashboard or the previous worker's last successful health check.
async function replaceWorker(router, role, traffic) {
  const status = () => dnsCommand(router, role + "-status");
  const before = (await status()).lan;
  assert(Number(before) > 1);
  await Promise.all([traffic?.(), dnsCommand(router, "stop-lan-" + role)]);
  const until = performance.now() + 30000;
  while (performance.now() < until) {
    const current = (await status()).lan;
    if (current !== before && Number(current) > 1) return;
    await delay(150);
  }
  assert.fail(role + " worker was not replaced");
}

const server = Buffer.from([10,42,0,1]);

function wiredLink(t, path, last, stopping) {
  return openDhcp(t, path, {
    stopping,
    mac:Buffer.from("525400000201","hex"), server, router:server, dns:server,
    first:Buffer.from([10,42,0,100]), last:Buffer.from([10,42,0,last]),
    mask:Buffer.from([255,255,255,0]), leaseSeconds:3600, durable:true, reference:!nativeDhcp,
  });
}

test(servicesProfile + " reconciles wired DHCP names in the local DNS zone", {
  skip:!["dns", "native"].includes(servicesProfile), timeout:120000,
}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-dns-names-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {radios:0});
  await router.expect(/^routing ready wan=eth1 lan=eth0$/);
  const link = await wiredLink(t, dir + "/lan", 150, router.stopping);
  // A separate wired peer can still query after a RELEASE or lease expiry.
  const reader = client(20);
  const {address:source} = await link.bind(reader, {hostname:"Reader"});
  const {expect, removed} = leaseLookups(link, reader, source);
  function release(peer, ciaddr) {
    link.send(peer, RELEASE, {ciaddr, selected:server, unicast:true});
    link.forget(ciaddr);
  }
  async function rename(peer, ciaddr, hostname) {
    const request = link.send(peer, REQUEST, {ciaddr, hostname, unicast:true});
    assert.deepEqual(await link.reply(request, ACK), ciaddr);
  }

  const desk = "dEsK.lan.test";
  await expect("reader.lan.test", source);
  await expect(desk);
  const first = client(1);
  const {address} = await link.bind(first, {hostname:"Desk"});
  const elapsed = await expect(desk, address);
  t.diagnostic("first lookup after ACK and ARP reached A in " + elapsed.toFixed(1) + " ms");
  await expect("desk.lan.test", null, {type:AAAA});
  let old = desk;
  for (const name of ["New-Desk", "Desk", "Repeat-1", "Repeat-2", "Desk", "New-Desk"]) {
    await rename(first, address, name);
    const current = name + ".lan.test";
    await expect(current, address);
    await expect(old);
    old = current;
  }
  async function duringExit() {
    // UDP loss is allowed during replacement. Every received answer must
    // belong to this batch and retain the correct local address.
    const batch = new Map();
    for (let i = 0; i < 8; i++) {
      const packet = query(old);
      batch.set(packet.readUInt16BE(), packet);
      link.sendDns(reader, source, packet);
    }
    while (batch.size) {
      const reply = await link.take(300);
      if (!reply) break;
      assert.equal(reply.port, 53);
      assert.deepEqual(reply.source, server);
      assert.deepEqual(reply.destination, reader.mac);
      assert.deepEqual(reply.target, source);
      const id = reply.data.readUInt16BE();
      const packet = batch.get(id);
      assert(packet);
      batch.delete(id);
      assert.deepEqual(reply.data, answer(packet, {aa:true, record:rr(A, address, 0)}));
    }
  }
  for (const role of ["dns", "dhcp"]) {
    await replaceWorker(router, role, role === "dns" ? duringExit : undefined);
    await expect("new-desk.lan.test", address);
    await expect(desk);
  }
  const second = client(2);
  const rival = await link.bind(second, {hostname:nativeDhcp ? "NEW-DESK.lan.test." : "NEW-DESK"});
  assert.notDeepEqual(rival.address, address);
  if (nativeDhcp) {
    await removed("new-desk.lan.test", address);
    await rename(second, rival.address, "Printer.LAN.TEST.");
    await expect("printer.lan.test", rival.address);
    await expect("new-desk.lan.test", address);
    for (const invalid of ["printer_name", "printer.other.test", "printer.sub.lan.test"]) {
      await rename(second, rival.address, invalid);
      await removed("printer.lan.test", rival.address);
      await expect(invalid.includes(".") ? invalid : invalid + ".lan.test");
      await rename(second, rival.address, "Printer");
      await expect("printer.lan.test", rival.address);
    }
    await rename(second, rival.address, "origin.test");
    await removed("printer.lan.test", rival.address);
    await expect("origin.test", Buffer.from([192,0,2,1]));
    await rename(second, rival.address, "rescue.test");
    await expect("rescue.test");
  } else {
    // The pinned dnsmasq publishes only the last claimant. A separate
    // renewal fences the transition from the first address to the second.
    await rename(reader, source, "Reader-2");
    await expect("reader-2.lan.test", source);
    await expect("new-desk.lan.test", rival.address);
    // It also removes the domain before publishing a hostname. A former
    // owner has to renew before its name reappears in the lease file.
    await rename(second, rival.address, "Foreign.elsewhere.test");
    await expect("foreign.lan.test", rival.address);
    await expect("foreign.elsewhere.test");
    await expect("new-desk.lan.test");
    await rename(first, address, "New-Desk");
    await expect("new-desk.lan.test", address);
    await rename(reader, source, "Reader");
    await expect("reader.lan.test", source);
  }
  release(second, rival.address);
  if (!nativeDhcp) await removed("foreign.lan.test", rival.address);
  release(first, address);
  await removed("new-desk.lan.test", address);
  const next = client(3);
  const lease = await link.bind(next, {hostname:"Desk", requested:address, seconds:8});
  assert.deepEqual(lease.address, address);
  await expect(desk, address);
  await expect("new-desk.lan.test");
  if (nativeDhcp) {
    link.forget(address);
    await removed(desk, address, 16000);
  } else {
    // The pinned dnsmasq grants a minimum of two minutes.
    release(next, address);
    await removed(desk, address);
  }
});

test(servicesProfile + " restricts local names to the active DHCP pool across rollback", {
  skip:!["dns", "native"].includes(servicesProfile), timeout:150000,
}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-dns-pool-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["switch","02:01"]], undefined, {radios:0});
  await router.expect(/^init: ready pid=1$/);
  const reader = client(20), peer = client(21);
  await shareLan(router, dir, reader.mac, peer.mac);
  await router.expect(/^routing ready wan=eth1 lan=eth0$/);
  const port = await loopbackPort();
  const relay = boot(t, dir, "client", [["lan","02:02"]], port);
  await relay.expect(/lease=10\.42\.0\..*gateway=10\.42\.0\.1/);
  await relay.expect(/^relay ready$/);
  const page = await admin(t, port, {services:wiredServices});
  const {settings} = await networkOnReload(page);
  const link = await wiredLink(t, dir + "/peer", 155, router.stopping);
  const {address:source} = await link.bind(reader, {hostname:"Reader"});
  const {expect, removed} = leaseLookups(link, reader, source);
  await expect("reader.lan.test", source);

  async function trial(value) {
    await accepted(page, "config", value);
    await router.expect(/^settings pending$/);
    await page.locator("#confirm:enabled").waitFor();
  }
  async function confirm() {
    await page.locator("#confirm:enabled").click();
    await router.expect(/^settings committed$/);
    await page.locator("#apply:enabled").waitFor({state:"attached"});
  }
  const address = Buffer.from([10,42,0,155]);
  const name = "scope.lan.test";
  await trial({...settings, last:address.join(".")});
  await confirm();
  const lease = await link.bind(peer, {hostname:"Scope", requested:address});
  assert.deepEqual(lease.address, address);
  await expect(name, address);
  await trial(settings);
  await removed(name, address);
  await router.expect(/^settings restored$/, 65000);
  await expect("reader.lan.test", source);
  await expect(name, address);
  await trial(settings);
  await confirm();
  await removed(name, address);
});
