import { verifyDns } from "./switch-dns.mjs";
// Independent Ethernet client. No host sockets or guest lease introspection.
import assert from "node:assert/strict";
import { setTimeout as sleep } from "node:timers/promises";

const server = [192, 0, 2, 1];
const mac = [2, 0, 0, 0, 7, 1];
const broadcast = Buffer.alloc(6, 255);
function checksum(ip) {
  let sum = 0;
  for (let i = 0; i < 20; i += 2) sum += ip.readUInt16BE(i);
  while (sum > 65535) sum = (sum & 65535) + (sum >>> 16);
  return 65535 - sum;
}

export function packet(
  id,
  type,
  xid,
  { address, requested, seconds = 60, corrupt = false },
  server = [192, 0, 2, 1],
) {
  const frame = Buffer.alloc(342);
  frame.set(address ? mac : broadcast);
  frame.set([2, 0, 0, 0, 1, id], 6);
  frame.writeUInt16BE(0x0800, 12);
  const ip = frame.subarray(14);
  ip[0] = 0x45;
  ip.writeUInt16BE(ip.length, 2);
  ip.set([64, 17], 8);
  if (address) ip.set([...server.slice(0, 3), address], 12);
  ip.set(address ? server : [255, 255, 255, 255], 16);
  ip.writeUInt16BE(checksum(ip) ^ Number(corrupt), 10);
  ip.set([0, 68, 0, 67, 1, 52], 20);
  const boot = ip.subarray(28);
  boot.set([1, 1, 6, 0]);
  boot.writeUInt32BE(xid, 4);
  if (!address) boot[10] = 128;
  boot.set(ip.subarray(12, 16), 12);
  boot.set(frame.subarray(6, 12), 28);
  const options = [99, 130, 83, 99, 53, 1, type];
  if (requested) options.push(50, 4, ...server.slice(0, 3), requested);
  if (requested || type === 7) options.push(54, 4, ...server);
  if (type !== 7) options.push(51, 4, 0, 0, 0, seconds);
  boot.set([...options, 255], 236);
  const wire = Buffer.alloc(frame.length + 4);
  wire.writeUInt32BE(frame.length);
  wire.set(frame, 4);
  return wire;
}

export async function verifyDhcp(exchange, changeProfile) {
  let xid = 42;
  let dns;
  async function send(id, type, expected, args = {}) {
    const wire = packet(id, type, xid, args);
    const response = await exchange(id, wire);
    if (!expected) {
      assert.equal(response.length, 0);
      return;
    }
    assert(response.length >= 286, "missing reply for client " + id + " type " + type);
    assert.equal(response.readUInt32BE(), response.length - 4);
    const frame = response.subarray(4);
    assert.deepEqual(
      frame.subarray(0, 6),
      args.address && expected !== 6 ? wire.subarray(10, 16) : broadcast,
    );
    assert.deepEqual([...frame.subarray(6, 12)], mac);
    assert.equal(checksum(frame.subarray(14)), 0);
    assert.deepEqual([...frame.subarray(26, 30)], server);
    assert.deepEqual([...frame.subarray(34, 38)], [0, 67, 0, 68]);
    const boot = frame.subarray(42);
    assert.equal(boot[0], 2);
    assert.equal(boot.readUInt32BE(4), xid);
    assert.deepEqual(boot.subarray(28, 34), wire.subarray(10, 16));
    assert.equal(boot.readUInt32BE(236), 0x63825363);
    const options = new Map();
    for (let i = 240; i < boot.length && boot[i] !== 255; ) {
      const key = boot[i++];
      if (!key) continue;
      const size = boot[i++];
      options.set(key, boot.subarray(i, i + size));
      i += size;
    }
    assert.equal(options.get(53)[0], expected);
    assert.deepEqual([...options.get(54)], server);
    if (expected === 6) return;
    assert.deepEqual([...options.get(1)], [255, 255, 255, 0]);
    assert(!options.has(3));
    assert.deepEqual([...options.get(6)], server);
    if (expected === 5) dns = options.get(6);
    assert.equal(options.get(51).readUInt32BE(), args.seconds ?? 60);
    assert.deepEqual([...boot.subarray(16, 19)], [192, 0, 2]);
    assert(boot[19] >= 100 && boot[19] <= 103);
    return boot[19];
  }
  async function bind(id, seconds = 60) {
    xid++;
    const requested = await send(id, 1, 2, { seconds });
    assert.equal(await send(id, 3, 5, { requested, seconds }), requested);
    return requested;
  }
  await send(1, 1, 0, { corrupt: true });
  const a = await bind(1, 8);
  const arp = Buffer.alloc(64);
  arp.writeUInt32BE(60);
  arp.set(broadcast, 4);
  const client = [2, 0, 0, 0, 1, 1];
  arp.set(client, 10);
  arp.set([8, 6, 0, 1, 8, 0, 6, 4, 0, 1, ...client, 192, 0, 2, a], 16);
  arp.set(server, 42);
  const answer = await exchange(1, arp);
  assert.deepEqual(
    [...answer.subarray(4, 46)],
    [...client, ...mac, 8, 6, 0, 1, 8, 0, 6, 4, 0, 2, ...mac, ...server, ...client, 192, 0, 2, a],
  );
  xid++;
  assert.equal(await send(1, 3, 5, { address: a }), a);
  const resolvedMac = answer.subarray(26, 32);
  await verifyDns(exchange, dns, resolvedMac, 1, a);
  xid++;
  await send(2, 3, 6, { requested: a });
  const b = await bind(2),
    c = await bind(3),
    d = await bind(4, 8);
  assert.equal(new Set([a, b, c, d]).size, 4);
  await send(5, 1, 0);
  await send(1, 7, 0, { address: a });
  assert.equal(await bind(5), a);
  console.log("DHCP allocation, renewal, NAK, exhaustion and release verified");
  await sleep(8500);
  assert.equal(await bind(1), d);
  console.log("DHCP expiry verified");
  await changeProfile("D");
  await verifyDns(exchange, dns, resolvedMac, 2, b, true);
  await send(2, 1, 0);
  await changeProfile("V");
  await verifyDns(exchange, dns, resolvedMac, 1, d, true);
  await send(1, 1, 0);
  console.log("disabled port and VLAN isolation verified");
}
