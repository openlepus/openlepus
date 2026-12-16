import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { dirname } from "node:path";
import test from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { crc32 } from "node:zlib";
import { ACK, DECLINE, DISCOVER, RELEASE, REQUEST, client, openDhcp } from "./dhcp-client.mjs";
import { boot, routerCpus, servicesProfile } from "./router-lab.mjs";
import { serviceLan } from "./service-client.mjs";

async function wiredRouter(t, dir, options) {
  const wired = {wan:"eth1", lan:"eth0", ...options};
  const cpus = routerCpus === "1" ? 2 : 1;
  let owners = 0;
  const onLine = line => { if (line === "startup owner") owners++; };
  const device = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], undefined, {wired, cpus, onLine});
  await device.expect(/^routing ready wan=eth1 lan=eth0$/);
  assert.equal(owners, 1);
}

const mac = Buffer.from("525400001201", "hex"), server = Buffer.from([10,42,0,1]);

async function verifyDns(link, peer, address) {
  const name = Buffer.from("\x05ready\x09openlepus\x04test\x00", "ascii");
  const query = Buffer.from([0x71,1,0,0,0,1,0,0,0,0,0,0,...name,0,16,0,1]);
  const reply = await link.dns(peer, address, query);
  assert.equal(reply.readUInt16BE(), 0x7101);
  assert.equal(reply[3] & 15, 0);
  assert.deepEqual(reply.subarray(-6), Buffer.from("\x05wired", "ascii"));
}

test("returning client on a cold boot with the original state disk", {timeout:120000}, async t => {
  const {path, scope, device} = await serviceLan(t, true);
  const first = await openDhcp(t, path, scope);
  const owner = client(1,255), disputed = client(2), released = client(3,0), absent = client(4);
  const {address} = await first.bind(owner);
  const conflict = (await first.bind(disputed)).address;
  const free = (await first.bind(released)).address;
  const protectedIP = (await first.bind(absent)).address;
  first.send(disputed, DECLINE, {requested:conflict, selected:scope.server});
  first.send(released, RELEASE, {ciaddr:free, selected:scope.server, unicast:true});
  // Observe a later ACK before cutting power. There is no shutdown flush.
  await first.reply(first.send(owner, REQUEST, {ciaddr:address, unicast:true}), ACK);
  await device.stop();
  const dir = dirname(path);
  for (const name of ["wan", "lan"]) await rm(dir + "/" + name, {force:true});
  await wiredRouter(t, dir, {reuseState:true});
  const second = await openDhcp(t, path, scope);
  const start = performance.now();
  const request = second.send(owner, REQUEST, {requested:address, flag:true});
  if (scope.reference) {
    // The baseline starts empty. Measure its DORA separately from the
    // deliberately short client wait before falling back from INIT-REBOOT.
    await second.quiet();
    const fallback = await second.bind(owner, {requested:address});
    t.diagnostic("dnsmasq fallback DORA to ARP " + fallback.ms.toFixed(1) + " ms");
  } else {
    assert.deepEqual(await second.reply(request, ACK), address);
    await second.resolve(owner, address);
  }
  t.diagnostic(servicesProfile + " INIT-REBOOT to ARP " + (performance.now() - start).toFixed(1) + " ms");
  if (scope.reference) return;
  // Two live leases, one declined address and a single released slot.
  const rival = await second.bind(client(5), {requested:protectedIP});
  assert.deepEqual(rival.address, free);
  second.send(client(6), DISCOVER, {requested:conflict, flag:true});
  await second.quiet();
  const returning = second.send(absent, REQUEST, {requested:protectedIP, flag:true});
  assert.deepEqual(await second.reply(returning, ACK), protectedIP);
});

for (const condition of ["missing archive", "damaged archive", "read-only disk"]) {
  test(condition + " stops grants but preserves local DNS", {
    skip:servicesProfile !== "dhcp", timeout:60000,
  }, async t => {
    const dir = await mkdtemp("/tmp/openlepus-dhcp-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    await mkdir(dir + "/seed");
    await writeFile(dir + "/seed/dhcp-lan.v1.initialized", "OL-DHCP1");
    const readOnly = condition === "read-only disk";
    if (readOnly) {
      const archive = leaseArchive(client(3), Buffer.from([10,42,0,100]), 1, 2);
      await writeFile(dir + "/seed/dhcp-lan.v1", archive);
    } else if (condition === "damaged archive") {
      await writeFile(dir + "/seed/dhcp-lan.v1", "OL-DHCP1");
    }
    await wiredRouter(t, dir, {seed:true, stateDisk:readOnly ? "read-only" : undefined});
    const link = await openDhcp(t, dir + "/lan", {mac, server});
    const peer = client(1), address = Buffer.from([10,42,0,9]);
    await link.resolve(peer, address);
    link.send(peer, DISCOVER, {flag:true});
    await link.quiet();
    await verifyDns(link, peer, address);
    if (readOnly) {
      // The last protected address has aged out. Becoming empty must
      // never turn a passive observer into a DHCP server.
      await sleep(3000);
      link.send(peer, DISCOVER, {flag:true});
      await link.quiet();
      await verifyDns(link, peer, address);
    }
  });
}

// Construct the previous boot's archive independently of the worker.
// Keep one client on this subnet. Fill every other slot with an old
// address, a maximum-length client ID and a maximum-length hostname.
function leaseArchive(peer, address, count, seconds) {
  const header = Buffer.alloc(34);
  header.write("OL-DHCP1");
  Buffer.from("112233445566478899aabbccddeeff00", "hex").copy(header, 8);
  header.writeUInt16BE(count, 32);
  function lease(ip, hardware, id, name) {
    const row = Buffer.alloc(16 + id.length + name.length);
    row[0] = 1;
    row.writeUInt32BE(ip, 1);
    row.writeUInt16BE(seconds, 5);
    hardware.copy(row, 7);
    row.writeUInt16BE(id.length, 13);
    row[15] = name.length;
    id.copy(row, 16);
    name.copy(row, 16 + id.length);
    return row;
  }
  const rows = [header, lease(address.readUInt32BE(), peer.mac, peer.id, Buffer.alloc(0))];
  const id = Buffer.alloc(1472, 0xff), hardware = Buffer.from("020000000000", "hex");
  const name = Buffer.alloc(255, 0x61);
  for (let i = 0; i < count - 1; i++) {
    hardware.writeUInt32BE(i, 2);
    id.writeUInt32BE(i, 1);
    rows.push(lease(0x0a000001 + i, hardware, id, name));
  }
  const bytes = Buffer.concat(rows);
  const trailer = Buffer.alloc(4);
  trailer.writeUInt32BE(crc32(bytes));
  return Buffer.concat([bytes, trailer]);
}

test("full 4096-slot archive allows DNS during recovery and a durable renewal", {
  skip:servicesProfile !== "dhcp", timeout:105000,
}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-full-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const peer = client(1), first = Buffer.from([10,42,0,100]);
  await mkdir(dir + "/seed");
  await writeFile(dir + "/seed/dhcp-lan.v1.initialized", "OL-DHCP1");
  await writeFile(dir + "/seed/dhcp-lan.v1", leaseArchive(peer, first, 4096, 3600));
  await writeFile(dir + "/seed/dhcp-lan.v1.tmp", "interrupted");
  await wiredRouter(t, dir, {seed:true});
  const scope = {mac, server, first, last:Buffer.from([10,42,0,150]), router:server,
    dns:server, mask:Buffer.from([255,255,255,0]), leaseSeconds:3600, durable:true, timeout:45000};
  const link = await openDhcp(t, dir + "/lan", scope);
  const admin = client(2), address = Buffer.from([10,42,0,9]);
  await link.resolve(admin, address);
  await verifyDns(link, admin, address);
  // The client bounds option 51 by the actual elapsed time to receipt.
  const request = link.send(peer, REQUEST, {requested:first, flag:true});
  assert.deepEqual(await link.reply(request, ACK), first);
  t.diagnostic("full archive INIT-REBOOT to ACK " + (performance.now() - request.sentAt).toFixed(1) + " ms");
  await link.resolve(peer, first);
  await verifyDns(link, peer, first);
});
