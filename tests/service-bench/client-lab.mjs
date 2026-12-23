import assert from "node:assert/strict";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { createConnection } from "node:net";
import { dnsCommand } from "../service-layouts/lab/controller.mjs";
import { client, openDhcp, shareLan } from "../service-layouts/lab/dhcp-client.mjs";
import { loopbackPort } from "../service-layouts/lab/loopback.mjs";
import { admin, boot, firmware, nativeDhcp, servicesProfile, wiredServices } from "../service-layouts/lab/router-lab.mjs";

// The overload pass needs fresh misses well beyond either cache limit.
export const questions = Array.from({length:1024}, (_, i) => {
  const label = Buffer.from("q" + String(i).padStart(2, "0"));
  return Buffer.from([label.length, ...label, 7, ...Buffer.from("example"), 0, 0,1, 0,1]);
});
const answer = i => i < 254 ? [203,0,113,i+1] : [198,18,i>>8,i&255];

export function checkAnswer(data, request, index) {
  assert.equal(data.readUInt16BE(), request.readUInt16BE());
  assert.equal(data.readUInt16BE(2) & 0xfa0f, 0x8000);
  assert.equal(data.readUInt16BE(4), 1);
  assert.equal(data.readUInt16BE(6), 1);
  assert.deepEqual(data.subarray(12, request.length), request.subarray(12));
  if (index === null) {
    assert.deepEqual(data.subarray(-16,-12), Buffer.from([0,16,0,1]));
    assert.deepEqual(data.subarray(-8), Buffer.from([0,6,5,...Buffer.from("wired")]));
  } else {
    assert.deepEqual(data.subarray(-14,-10), Buffer.from([0,1,0,1]));
    const ttl = data.readUInt32BE(data.length - 10);
    assert(ttl > 0 && ttl <= 60);
    assert.deepEqual(data.subarray(-6), Buffer.from([0,4,...answer(index)]));
  }
}

// Respond only on QEMU's private Ethernet stream, with no host IP sockets
// or external resolver. Count forwards independently of the LAN replies.
async function upstream(t, path, count) {
  const socket = createConnection({path});
  t.after(() => socket.destroy());
  await once(socket, "connect");
  const mac = Buffer.from("525400000102", "hex"), router = Buffer.from("525400000101", "hex");
  const address = Buffer.from([192,0,2,1]), source = Buffer.from([192,0,2,2]);
  const forwards = Array(count).fill(0);
  const lookup = new Map(questions.slice(0,count).map((q,i) => [q.toString("latin1"),i]));
  const held = [];
  let batch;
  function respond(frame) {
    if (frame.length < 42) return;
    const type = frame.readUInt16BE(12);
    if (type === 0x0806 && frame.readUInt16BE(20) === 1 && frame.subarray(38,42).equals(address)) {
      socket.write(Buffer.from([0,0,0,42, ...router, ...mac, 8,6, 0,1,8,0,6,4,0,2,
        ...mac, ...address, ...router, ...frame.subarray(28,32)]));
      return;
    }
    if (type !== 0x0800 || frame[23] !== 17 || frame.readUInt16BE(36) !== 53) return;
    assert.equal(frame[14], 0x45);
    assert.deepEqual(frame.subarray(0,6), mac);
    assert.deepEqual(frame.subarray(6,12), router);
    assert.deepEqual(frame.subarray(26,30), source);
    assert.deepEqual(frame.subarray(30,34), address);
    const query = frame.subarray(42);
    assert.equal(query.readUInt16BE(4), 1);
    const question = query.subarray(12, query.indexOf(0, 12) + 5);
    // dnsmasq may randomize the case of the name sent upstream.
    const name = question.toString("latin1").toLowerCase();
    const i = lookup.get(name);
    assert(i !== undefined, "unexpected upstream question");
    forwards[i]++;
    const response = Buffer.from([query[0],query[1], 0x81,0x80, 0,1, 0,1, 0,0, 0,0, ...question,
      0xc0,12, 0,1, 0,1, 0,0,0,60, 0,4, ...answer(i)]);
    const reply = Buffer.alloc(4 + 42 + response.length);
    reply.writeUInt32BE(reply.length - 4);
    reply.set([...router, ...mac, 8,0], 4);
    const ip = reply.subarray(18);
    ip[0] = 0x45;
    ip.writeUInt16BE(ip.length, 2);
    ip.set([64,17, 0,0, ...address, ...source], 8);
    let sum = 0;
    for (let j = 0; j < 20; j += 2) sum += ip.readUInt16BE(j);
    while (sum > 65535) sum = (sum & 65535) + (sum >>> 16);
    ip.writeUInt16BE(65535 - sum, 10);
    const udp = ip.subarray(20);
    udp.writeUInt16BE(53);
    udp.writeUInt16BE(frame.readUInt16BE(34), 2);
    udp.writeUInt16BE(udp.length, 4);
    response.copy(udp, 8);
    if (batch?.indices.has(i) && batch.released === null) {
      if (batch.started === null) {
        batch.started = performance.now();
        batch.first();
      }
      assert(held.length < 80, "upstream fixture reached its bound");
      held.push(reply);
      batch.peak = Math.max(batch.peak, held.length);
    } else socket.write(reply);
  }
  let tail = Buffer.alloc(0);
  socket.on("data", chunk => {
    tail = Buffer.concat([tail, chunk]);
    while (tail.length >= 4) {
      const size = tail.readUInt32BE();
      assert(size <= 65535);
      if (tail.length < size + 4) break;
      respond(tail.subarray(4, size + 4));
      tail = tail.subarray(size + 4);
    }
  });
  return {forwards,
    hold(indices, first) {
      assert.equal(held.length, 0);
      assert(!batch || batch.released !== null);
      batch = {indices:new Set(indices), first, started:null, released:null, peak:0};
      return batch;
    },
    release() {
      assert.equal(batch.released, null);
      batch.released = performance.now();
      for (const frame of held.splice(0)) socket.write(frame);
    },
  };
}

// A static occupant already participates in ARP via openDhcp.resolve.
// It also answers directed ICMP echo requests from the guest router.
export function probe(frame, {mac, server, occupant}) {
  if (!occupant || !frame.subarray(6,12).equals(mac)) return;
  const protocol = frame.readUInt16BE(12);
  if (protocol === 0x0806 && frame.readUInt16BE(20) === 1 &&
      frame.subarray(38,42).equals(occupant.address)) occupant.arps++;
  const ip = frame.subarray(14);
  if (protocol !== 0x0800 || ip[0] !== 0x45 || ip[9] !== 1 ||
      !ip.subarray(12,16).equals(server) || !ip.subarray(16,20).equals(occupant.address) ||
      !frame.subarray(0,6).equals(occupant.client.mac)) return;
  const size = ip.readUInt16BE(2);
  if (size < 28 || size > ip.length || ip[20] !== 8 || ip[21] !== 0) return;
  const reply = Buffer.alloc(4 + 14 + size);
  reply.writeUInt32BE(reply.length - 4);
  reply.set([...mac, ...occupant.client.mac, 8,0], 4);
  reply.set(ip.subarray(0,size),18);
  // Swapping the addresses preserves the IPv4 header checksum.
  reply.set(occupant.address,30);
  reply.set(server,34);
  const payload = reply.subarray(38);
  payload[0] = 0;
  payload.writeUInt16BE(0,2);
  let sum = 0;
  for (let i = 0; i < payload.length; i += 2) sum += (payload[i] << 8) + (payload[i+1] || 0);
  while (sum > 65535) sum = (sum & 65535) + (sum >>> 16);
  payload.writeUInt16BE(65535 - sum, 2);
  occupant.echoes++;
  return reply;
}

// The lab controller verifies the executable and role behind each PID
// before reading smaps_rollup. A shared dnsmasq is counted only once.
export async function lanPss(router, sampled) {
  router.send("dhcp-status");
  await router.expect(/^init: dhcp-status$/);
  const [, dhcp] = await router.expect(/^owner: pids lan-dhcp=(\d+) radio-dhcp=0$/);
  const [, dnsKiB, dhcpKiB, at] = await router.expect(
    /^owner: lan-pss-kib dns=(\d+) dhcp=(\d+|shared) at=(\d+)$/,
  );
  // The controller already rechecked both owners around smaps_rollup.
  // Time that report separately from the next command for the PID.
  sampled?.();
  const {lan:dns} = await dnsCommand(router, "dns-status");
  assert(+dns > 1 && +dhcp > 1 && +dnsKiB > 0);
  const shared = servicesProfile === "combined";
  assert.equal(dns === dhcp, shared);
  assert(shared ? dhcpKiB === "shared" : +dhcpKiB > 0);
  return {dns, dhcp, at:+at, dnsKiB:+dnsKiB, totalKiB:+dnsKiB + (shared ? 0 : +dhcpKiB)};
}

// All client passes use the same lab root with its verified stop commands.
// The headless controller experiment uses the wired root and an observer.
export async function clientLab(t, count = 64, managedClients = 0) {
  assert(!firmware);
  const dir = await mkdtemp("/tmp/openlepus-client-bench-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],[managedClients ? "switch" : "lan","02:01"]], undefined,
    {radios:0, cpus:1});
  const [command] = await router.expect(/^Kernel command line: .*$/);
  const profile = command.match(/ OPENLEPUS_SERVICES=(\S+)/)?.[1] ?? "combined";
  assert.equal(profile, servicesProfile);
  if (managedClients) {
    await router.expect(/^init: ready pid=1$/);
    const ids = [...Array.from({length:managedClients}, (_, i) => i+1), 240, 241];
    await shareLan(router, dir, ...ids.map(i => client(i).mac));
  }
  await router.expect(/^routing ready wan=eth1 lan=eth0$/);
  const wan = await upstream(t, dir + "/wan", count);
  let page, relayAddress;
  if (managedClients) {
    const port = await loopbackPort();
    const relay = boot(t, dir, "client", [["lan","02:02"]], port);
    const [, address] = await relay.expect(/^lease=(10\.42\.0\.\d+) .*gateway=10\.42\.0\.1 /);
    relayAddress = Buffer.from(address.split(".").map(Number));
    await relay.expect(/^relay ready$/);
    page = await admin(t, port, {services:wiredServices});
  }
  const server = Buffer.from([10,42,0,1]);
  const scope = {
    stopping:router.stopping,
    mac:Buffer.from("525400000201","hex"), server, mask:Buffer.from([255,255,255,0]),
    first:Buffer.from([10,42,0,100]), last:Buffer.from([10,42,0,150]),
    leaseSeconds:3600, router:server, dns:server, reference:!nativeDhcp, durable:true, relayAddress,
  };
  const link = await openDhcp(t, dir + (managedClients ? "/peer" : "/lan"), scope, frame => probe(frame, scope));
  return {router, wan, scope, link, page};
}
