import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createSocket } from "node:dgram";
import { EventEmitter, once } from "node:events";
import { createConnection, createServer } from "node:net";
import { createInterface } from "node:readline";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { A, AAAA, TXT, answer, frame, labels, long, opt, query, rr } from "./dns-wire.mjs";

// Numeric loopback endpoints only. The two resolvers answer exclusively
// when instructed by the test. Every unexpected query stays observable.
const host = "127.0.0.1";
const inflight = 32; // Match the host fixture's configured upstream limit.
const PRIVATE = 65280;
const ip = (last, ttl) => rr(A, [192,0,2,last], ttl);
const soa = ttl => rr(6, [...labels("ns.example"), ...labels("hostmaster.example"),
  ...long(1), ...long(60), ...long(60), ...long(600), ...long(2)], ttl);

function mailbox(label) {
  const events = new EventEmitter(), pending = [];
  return {
    put(item) { pending.push(item); events.emit("arrival"); },
    empty() { assert.equal(pending.length, 0, "unexpected " + label); },
    async take(matches = () => true) {
      const signal = AbortSignal.timeout(3000);
      for (;;) {
        const index = pending.findIndex(matches);
        if (index >= 0) return pending.splice(index, 1)[0];
        await once(events, "arrival", {signal}).catch(() => assert.fail("missing " + label));
      }
    },
  };
}

// Reserve TCP and UDP together. A free TCP port alone can already have a
// UDP owner, particularly when multiple test jobs share the same runner.
async function endpoints() {
  for (let i = 0; i < 10; i++) {
    const tcp = createServer().listen(0, host);
    await once(tcp, "listening");
    const {port} = tcp.address();
    const udp = createSocket("udp4");
    try {
      udp.bind(port, host);
      await once(udp, "listening");
      assert(port > 1023);
      return {tcp, udp, port, async close() {
        const done = Promise.all([once(udp, "close"), once(tcp, "close")]);
        udp.close();
        tcp.close();
        await done;
      }};
    } catch (err) {
      tcp.close();
      udp.close();
      if (err.code !== "EADDRINUSE") throw err;
    }
  }
  assert.fail("no loopback port available for both transports");
}

function frames(socket, receive) {
  let tail = Buffer.alloc(0);
  socket.on("data", chunk => {
    tail = Buffer.concat([tail, chunk]);
    while (tail.length >= 2) {
      const end = tail.readUInt16BE() + 2;
      if (tail.length < end) break;
      receive(tail.subarray(2, end));
      tail = tail.subarray(end);
    }
  });
}

async function resolver(t) {
  const pair = await endpoints();
  const inbox = mailbox("upstream request on port " + pair.port);
  const peers = new Set();
  pair.udp.on("message", (packet, peer) => {
    assert.equal(peer.address, host);
    inbox.put({packet, tcp:false, send:bytes => pair.udp.send(bytes, peer.port, host)});
  });
  pair.tcp.on("connection", socket => {
    peers.add(socket);
    socket.on("close", () => peers.delete(socket));
    frames(socket, packet => inbox.put({packet, tcp:true, send:bytes => socket.end(frame(bytes))}));
  });
  t.after(async () => {
    for (const socket of peers) socket.destroy();
    await pair.close();
  });
  return {
    port:pair.port, empty:inbox.empty,
    async expectDisconnected() {
      // Observe EOF before the normal one-second exchange timeout.
      const signal = AbortSignal.timeout(500);
      await Promise.all([...peers].map(socket => once(socket, "close", {signal})));
      assert.equal(peers.size, 0);
    },
    async receive(query, tcp = false) {
      // The forwarder owns the upstream ID. Check every other octet.
      const request = await inbox.take(r => r.packet.subarray(2).equals(query.subarray(2)));
      assert.equal(request.tcp, tcp);
      return options => request.send(answer(request.packet, options));
    },
  };
}

async function start(t, upstream) {
  const executable = process.env.OPENLEPUS_DNS_FIXTURE;
  assert(executable, "set OPENLEPUS_DNS_FIXTURE to the host DNS test executable");
  const reservation = await endpoints();
  const {port} = reservation;
  await reservation.close();
  const lines = mailbox("fixture acknowledgement");
  const child = spawn(executable, [String(port), String(upstream.port)], {stdio:["pipe","pipe","inherit"]});
  createInterface({input:child.stdout}).on("line", lines.put);
  t.after(() => child.kill("SIGKILL"));
  await once(child, "spawn");
  const closed = once(child, "close");
  assert.equal(await lines.take(), "ready");
  return {
    port,
    async replace(next) {
      child.stdin.write("resolver " + next.port + "\n");
      assert.equal(await lines.take(), "changed");
    },
    async stop() {
      child.stdin.end();
      assert.deepEqual(await closed, [0, null]);
      lines.empty();
    },
  };
}

async function client(t, port, tcp = false) {
  const inbox = mailbox("client reply");
  const socket = tcp ? createConnection({host, port}) : createSocket("udp4");
  if (tcp) {
    t.after(() => socket.destroy());
    frames(socket, inbox.put);
  } else {
    t.after(() => socket.close());
    socket.on("message", inbox.put);
    socket.connect(port, host);
  }
  await once(socket, "connect");
  return {
    socket, empty:inbox.empty, read:inbox.take,
    send(q) { if (tcp) socket.write(frame(q)); else socket.send(q); },
    async expect(q, reply) {
      const packet = await inbox.take();
      const expected = answer(q, reply);
      // A local answer can also set AA and omit recursion availability.
      assert.equal(packet.readUInt16BE(2) & 0xfb7f, expected.readUInt16BE(2) & 0xfb7f);
      assert.equal(packet.readUInt16BE(), q.readUInt16BE());
      assert.deepEqual(packet.subarray(4), expected.subarray(4));
    },
  };
}

test("resolver replacement closes silent exchanges without another query", {timeout:10000}, async t => {
  const first = await resolver(t), second = await resolver(t);
  const server = await start(t, first);
  const tcp = await client(t, server.port, true);
  for (const [current, next] of [[first, second], [second, first], [first, first]]) {
    const question = query("quiet.example");
    tcp.send(question);
    await current.receive(question, true);
    await server.replace(next);
    await current.expectDisconnected();
    const local = query("origin.test");
    tcp.send(local);
    await tcp.expect(local, {record:ip(1, 0)});
  }
  await server.stop();
});

test("Linux DNS forwarding between isolated loopback peers", {timeout:30000}, async t => {
  const first = await resolver(t), second = await resolver(t);
  const server = await start(t, first);
  const udp = await client(t, server.port);
  const ready = () => query("ready.openlepus.test", TXT);
  const marker = {record:rr(TXT, [5,...Buffer.from("wired")], 0)};
  async function withoutForwarding(q, reply, peer = udp) {
    peer.send(q);
    await peer.expect(q, reply);
    first.empty();
    second.empty();
  }
  await withoutForwarding(ready(), marker);
  await withoutForwarding(query("origin.test"), {record:ip(1, 0)});
  await withoutForwarding(query("ready.openlepus.test"), {});
  await withoutForwarding(query("test"), {});
  await withoutForwarding(query("openlepus.test", AAAA), {});
  await withoutForwarding(query("absent.TeSt"), {code:3});
  const two = Buffer.concat([ready(), query("origin.test").subarray(12)]);
  two.writeUInt16BE(2, 4);
  udp.send(two);
  const error = await udp.read();
  assert.equal(error.readUInt16BE(), two.readUInt16BE());
  assert.equal(error.readUInt16BE(2) & 0x800f, 0x8001);
  await withoutForwarding(query("version.example", A, opt(1232, 1)), {extra:opt(1232, 0, 1)});
  t.diagnostic("Local TXT, A, NODATA, NXDOMAIN, FORMERR and BADVERS generated no upstream queries");

  // Hold A until AAAA completes. A serial resolver would hit its deadline.
  for (const code of [0,5]) {
    const name = code ? "refused.example" : "v4.example";
    const a = query(name), aaaa = query(name, AAAA);
    udp.send(a);
    udp.send(aaaa);
    const ipv4 = await first.receive(a);
    const ipv6 = await first.receive(aaaa);
    const negative = code ? {code} : {authority:soa(30)};
    ipv6(negative);
    await udp.expect(aaaa, code ? negative : {authority:soa(2)});
    ipv4({record:ip(10)});
    await udp.expect(a, {record:ip(10)});
    await withoutForwarding(query(name, AAAA), code ? negative : {authority:soa(2)});
    await withoutForwarding(query(name.toUpperCase()), {record:ip(10)});
  }
  t.diagnostic("Parallel A and AAAA preserved NODATA versus REFUSED and isolated cache entries");

  // A partial TCP length and a slow upstream must not block a local answer.
  const tcp = await client(t, server.port, true);
  const direct = query("direct.example");
  tcp.socket.write(frame(direct).subarray(0, 1));
  const slow = query("slow.example");
  udp.send(slow);
  const release = await first.receive(slow);
  await withoutForwarding(ready(), marker);
  tcp.socket.write(frame(direct).subarray(1));
  const directReply = await first.receive(direct, true);
  directReply({record:ip(11)});
  await tcp.expect(direct, {record:ip(11)});
  release({record:ip(12)});
  await udp.expect(slow, {record:ip(12)});

  const retry = query("retry.example");
  udp.send(retry);
  const truncated = await first.receive(retry);
  truncated({tc:true});
  const full = await first.receive(retry, true);
  full({record:ip(13)});
  await udp.expect(retry, {record:ip(13)});
  await withoutForwarding(query("retry.example"), {record:ip(13)});
  t.diagnostic("Local progress, partial TCP request, delayed UDP answer and one TCP retry after TC");

  // The CNAME target ends in a pointer to the example label in the question.
  for (const [type, data] of [[5,[4,...Buffer.from("host"),0xc0,18]], [PRIVATE,[0,1,255,12]]]) {
    const q = query("alias.example", type);
    udp.send(q);
    const send = await first.receive(q);
    const record = rr(type, data);
    send({record});
    await udp.expect(q, {record});
    await withoutForwarding(query("alias.example", type), {record});
  }

  const large = rr(TXT, [250,...Buffer.alloc(250, 1),250,...Buffer.alloc(250, 2)]);
  for (const size of [128,4096]) {
    const name = "size" + size + ".example";
    const q = query(name, TXT, opt(size));
    const clamped = Buffer.from(q);
    clamped.writeUInt16BE(size === 128 ? 512 : 1232, q.length - 8);
    udp.send(q);
    let send = await first.receive(clamped);
    if (size === 128) {
      send({tc:true});
      send = await first.receive(clamped, true);
    }
    send({record:large, extra:opt(4096)});
    await udp.expect(q, size === 128 ? {tc:true, extra:opt(1232)} : {record:large, extra:opt(1232)});
    // A small UDP client's TC response must not replace the full cached
    // answer. TCP returns the complete record with one fresh OPT.
    await withoutForwarding(query(name, TXT, opt(size)), {record:large, extra:opt(1232)}, tcp);
  }
  t.diagnostic("CNAME and opaque type cache hits, EDNS size limits, UDP truncation and full TCP cache hits");

  const missing = query("missing.example");
  udp.send(missing);
  const negative = await first.receive(missing);
  negative({code:3, authority:soa(30)});
  await udp.expect(missing, {code:3, authority:soa(2)});
  await withoutForwarding(query("missing.example", AAAA), {code:3, authority:soa(2)});
  // RFC 2308 §5. NXDOMAIN applies to the whole name. An independent
  // TCP client must get its own question and ID from the shared cache.
  await withoutForwarding(query("MiSSing.example", AAAA), {code:3, authority:soa(2)}, tcp);
  for (let i = 0; i < 2; i++) {
    const zero = query("volatile.example");
    udp.send(zero);
    const send = await first.receive(zero);
    send({record:ip(20 + i, 0)});
    await udp.expect(zero, {record:ip(20 + i, 0)});
  }

  const silent = query("silent.example");
  const stalled = query("silent.example", PRIVATE);
  udp.send(silent);
  tcp.send(stalled);
  await first.receive(silent);
  await first.receive(stalled, true);
  await withoutForwarding(ready(), marker);
  await udp.expect(silent, {code:2});
  await tcp.expect(stalled, {code:2});
  await withoutForwarding(query("silent.example"), {code:2});
  await withoutForwarding(query("silent.example", PRIVATE), {code:2});
  // Neither timeout is a name error. A different question can still succeed.
  const txt = query("silent.example", TXT);
  udp.send(txt);
  const text = await first.receive(txt), value = {record:rr(TXT, [2,111,107])};
  text(value);
  await udp.expect(txt, value);
  await delay(2100);
  const v6 = rr(AAAA, [0x20,1,0x0d,0xb8,...Buffer.alloc(11),1]);
  for (const [name, type, record] of [
    ["silent.example", A, ip(21)], ["silent.example", PRIVATE, rr(PRIVATE, [42])],
    ["missing.example", A, ip(21)], ["v4.example", AAAA, v6], ["refused.example", AAAA, v6],
  ]) {
    const q = query(name, type);
    udp.send(q);
    const send = await first.receive(q);
    send({record});
    await udp.expect(q, {record});
  }
  t.diagnostic("SOA-limited name error, zero TTL, question-specific UDP and TCP timeouts and recovery");

  // Submit one bounded batch without a per-request round trip. Upstream
  // arrival order is immaterial. Only the excess query should fail.
  const batch = Array.from({length:inflight + 1}, (_, i) => {
    const name = "pending" + i + ".example";
    return {name, packet:query(name)};
  });
  for (const job of batch) udp.send(job.packet);
  const busy = await udp.read();
  const rejected = batch.find(job => job.packet.readUInt16BE() === busy.readUInt16BE());
  assert(rejected);
  assert.deepEqual(busy, answer(rejected.packet, {code:2}));
  const [pending, ...rest] = batch.filter(job => job !== rejected);
  const late = await first.receive(pending.packet);
  for (const job of rest) await first.receive(job.packet);
  await withoutForwarding(ready(), marker);
  await withoutForwarding(query("silent.example"), {record:ip(21)});
  t.diagnostic("At the upstream limit, cached and local answers remained available");

  await server.replace(second);
  late({record:ip(30)});
  for (const name of [pending.name,"silent.example"]) {
    const q = query(name);
    udp.send(q);
    const send = await second.receive(q);
    send({record:ip(31)});
    await udp.expect(q, {record:ip(31)});
  }
  await delay(1100);
  const hit = query(pending.name);
  udp.send(hit);
  const aged = await udp.read();
  const ttl = aged.readUInt32BE(hit.length + 6);
  assert(ttl > 0 && ttl < 60);
  assert.deepEqual(aged, answer(hit, {record:ip(31, ttl)}));
  await server.replace(first);
  const restored = query(pending.name);
  udp.send(restored);
  const rollback = await first.receive(restored);
  rollback({record:ip(32)});
  await udp.expect(restored, {record:ip(32)});
  first.empty();
  second.empty();
  udp.empty();
  tcp.empty();
  await server.stop();
  t.diagnostic("Resolver replacement and rollback discarded late replies and invalidated previous cache entries");
});
