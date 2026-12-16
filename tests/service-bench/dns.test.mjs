import assert from "node:assert/strict";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { createConnection } from "node:net";
import test from "node:test";
import { dnsCommand } from "../e2e/controller.mjs";
import { client, openDhcp } from "../e2e/dhcp-client.mjs";
import { boot, firmware, nativeDhcp, servicesProfile } from "../e2e/router-lab.mjs";

// Two simulated LAN clients share a cache. Keep the working set below
// both cache limits and use a different answer for every question.
const questions = Array.from({length:32}, (_, i) =>
  Buffer.from([3, ...Buffer.from("q" + String(i).padStart(2, "0")), 7, ...Buffer.from("example"), 0, 0,1, 0,1]));
const answer = i => [203,0,113,i+1];

// Respond only on QEMU's private Ethernet stream, with no host IP sockets
// or external resolver. Count forwards independently of the LAN replies.
async function upstream(t, path) {
  const socket = createConnection({path});
  t.after(() => socket.destroy());
  await once(socket, "connect");
  const mac = Buffer.from("525400000102", "hex"), router = Buffer.from("525400000101", "hex");
  const address = Buffer.from([192,0,2,1]), source = Buffer.from([192,0,2,2]);
  const forwards = questions.map(() => 0);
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
    const i = questions.findIndex(q => q.toString("latin1") === name);
    assert(i >= 0, "unexpected upstream question");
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
    socket.write(reply);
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
  return forwards;
}

// The lab controller verifies the executable and role behind each PID
// before reading smaps_rollup. A shared dnsmasq is counted only once.
async function sample(router) {
  const {lan:dns} = await dnsCommand(router, "dns-status");
  router.send("dhcp-status");
  await router.expect(/^init: dhcp-status$/);
  const [, dhcp] = await router.expect(/^owner: pids lan-dhcp=(\d+) radio-dhcp=0$/);
  const [, dnsKiB, dhcpKiB, at] = await router.expect(
    /^owner: lan-pss-kib dns=(\d+) dhcp=(\d+|shared) at=(\d+)$/,
  );
  assert(+dns > 1 && +dhcp > 1 && +dnsKiB > 0);
  const shared = servicesProfile === "combined";
  assert.equal(dns === dhcp, shared);
  assert(shared ? dhcpKiB === "shared" : +dhcpKiB > 0);
  return {dns, dhcp, at:+at, dnsKiB:+dnsKiB, totalKiB:+dnsKiB + (shared ? 0 : +dhcpKiB)};
}

async function measure(t, timings, memory) {
  const dir = await mkdtemp("/tmp/openlepus-dns-bench-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {radios:0, cpus:1});
  const [command] = await router.expect(/^Kernel command line: .*$/);
  const profile = command.match(/ OPENLEPUS_SERVICES=(\S+)/)?.[1] ?? "combined";
  assert.equal(profile, servicesProfile);
  await router.expect(/^routing ready wan=eth1 lan=eth0$/);
  const forwards = await upstream(t, dir + "/wan");
  const server = Buffer.from([10,42,0,1]);
  const link = await openDhcp(t, dir + "/lan", {
    mac:Buffer.from("525400000201", "hex"), server, mask:Buffer.from([255,255,255,0]),
    first:Buffer.from([10,42,0,100]), last:Buffer.from([10,42,0,150]), leaseSeconds:3600,
    router:server, dns:server, reference:!nativeDhcp, durable:true,
  });
  const peers = [client(1), client(2)];
  const leases = [await link.bind(peers[0]), await link.bind(peers[1])];
  assert.notDeepEqual(leases[0].address, leases[1].address);
  router.send("owner-status");
  await router.expect(/^owner: lan-dns=1 radio-dns=0 proxy=1 ap=0 station=0$/);
  await router.expect(/^owner: lan-dhcp=1 radio-dhcp=0$/);
  const samples = [await sample(router)];
  for (const phase of ["cold","warm"]) {
    for (const [i, question] of questions.entries()) {
      const peer = (i + (phase === "warm" ? 1 : 0)) % 2;
      const query = Buffer.from([0x30 + peer,i, 1,0, 0,1, 0,0, 0,0, 0,0, ...question]);
      const start = performance.now();
      const reply = await link.dns(peers[peer], leases[peer].address, query);
      const ms = performance.now() - start;
      assert.equal(reply.readUInt16BE(), query.readUInt16BE());
      assert.equal(reply.readUInt16BE(2) & 0x820f, 0x8000);
      assert.equal(reply.readUInt16BE(4), 1);
      assert.equal(reply.readUInt16BE(6), 1);
      assert.deepEqual(reply.subarray(12, query.length), question);
      assert.deepEqual(reply.subarray(-14, -10), Buffer.from([0,1,0,1]));
      const ttl = reply.readUInt32BE(reply.length - 10);
      assert(ttl > 0 && ttl <= 60);
      assert.deepEqual(reply.subarray(-6), Buffer.from([0,4,...answer(i)]));
      assert.equal(forwards[i], 1, phase + " query " + i);
      timings[phase].push(ms);
    }
    samples.push(await sample(router));
  }
  assert.deepEqual(forwards, questions.map(() => 1));
  for (const row of samples) {
    assert.equal(row.dns, samples[0].dns);
    assert.equal(row.dhcp, samples[0].dhcp);
  }
  memory.push(...samples);
  t.diagnostic("upstream=" + forwards.length + " LAN PSS KiB before/cold/warm " + JSON.stringify(samples));
}

test(servicesProfile + " forwards cold DNS queries and reuses answers across two leases", async t => {
  assert(!firmware);
  const boots = Number(process.env.OPENLEPUS_BOOT_RUNS ?? 1);
  assert(Number.isInteger(boots) && boots >= 1 && boots <= 100);
  const timings = {cold:[], warm:[]}, memory = [];
  for (let i = 1; i <= boots; i++) {
    await t.test("boot " + i, {timeout:60000}, child => measure(child, timings, memory));
  }
  assert.equal(memory.length, boots * 3);
  for (const [phase, ms] of Object.entries(timings)) {
    assert.equal(ms.length, boots * questions.length);
    // Preserve sample order for comparisons that alternate providers
    // between boots. Never pool percentiles from separate runs.
    t.diagnostic(phase + " samples_us " + JSON.stringify(ms.map(v => Math.round(v * 1000))));
    ms.sort((a, b) => a - b);
    const rank = p => ms[Math.ceil(p * ms.length) - 1].toFixed(3);
    t.diagnostic(phase + " UDP ms n=" + ms.length + " p50=" + rank(.5) + " p95=" + rank(.95));
  }
  const peak = key => Math.max(...memory.map(s => s[key]));
  t.diagnostic("sampled LAN PSS peak KiB DNS=" + peak("dnsKiB") + " total=" + peak("totalKiB"));
});
