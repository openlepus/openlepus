import assert from "node:assert/strict";
import {once} from "node:events";
import {createConnection, createServer} from "node:net";
import {mkdtemp, rm} from "node:fs/promises";
import {boot} from "./router-lab.mjs";

// Observe the independent client's real packets. Forward complete Ethernet
// frames unchanged, except deliberately withholding DHCP replies after renewal.
export function frames(socket, failure, consume) {
  let tail = Buffer.alloc(0);
  socket.on("error", failure.reject);
  socket.on("data", chunk => {
    try {
      receive(chunk);
    } catch (error) {
      failure.reject(error);
      socket.destroy();
    }
  });
  function receive(chunk) {
    tail = Buffer.concat([tail, chunk]);
    while (tail.length >= 4) {
      const length = tail.readUInt32BE();
      assert(length >= 14 && length <= 65535);
      if (tail.length < length + 4) return;
      consume(tail.subarray(0, length + 4));
      tail = tail.subarray(length + 4);
    }
  }
}

function checksum(bytes) {
  let sum = 0;
  for (let i = 0; i < bytes.length; i += 2) sum += (bytes[i] << 8) | (bytes[i+1] ?? 0);
  while (sum > 65535) sum = (sum & 65535) + (sum >>> 16);
  return 65535 - sum;
}

function dhcp(frame) {
  const ethernet = frame.subarray(4);
  if (ethernet.readUInt16BE(12) !== 0x800 || ethernet.length < 42) return;
  const ip = ethernet.subarray(14);
  if (ip[9] !== 17) return;
  const udp = ip.subarray((ip[0] & 15) * 4);
  if (udp.length < 248 || ![67,68].includes(udp.readUInt16BE())) return;
  const body = udp.subarray(8);
  assert.equal(body.readUInt32BE(236), 0x63825363);
  const options = new Map();
  for (let i = 240; i < body.length;) {
    const code = body[i++];
    if (code === 255) break;
    if (!code) continue;
    const length = body[i++];
    assert(i + length <= body.length);
    options.set(code, body.subarray(i, i + length));
    i += length;
  }
  const size = udp.readUInt16BE(4);
  const pseudo = Buffer.from([...ip.subarray(12,20),0,17,size >>> 8,size & 255]);
  return {from:udp.readUInt16BE(), type:options.get(53)?.[0], options,
    source:ip.subarray(12,16).join("."),target:ip.subarray(16,20).join("."),
    validChecksum:udp.readUInt16BE(6) === 0 || checksum(Buffer.concat([pseudo,udp.subarray(0,size)])) === 0,
    clientId:options.get(61)?.toString("hex"), hardware:body.subarray(28,34).toString("hex"),
    xid:body.readUInt32BE(4), address:body.subarray(16,20), current:body.subarray(12,16),
    broadcast:ethernet.subarray(0,6).equals(Buffer.alloc(6,255))};
}

// The fixture asks for 40 s. The server commits a deadline before saving
// the lease and encodes its remaining whole seconds at delivery.
export function grantSeconds(options) {
  const seconds = options.get(51)?.readUInt32BE();
  assert(seconds === 40 || seconds === 39, `unexpected ACK lease: ${seconds}`);
  // udhcpc may omit the optional timers from its parameter request list.
  if (options.has(58)) assert.equal(options.get(58).readUInt32BE(), Math.floor(seconds / 2));
  if (options.has(59)) assert.equal(options.get(59).readUInt32BE(), Math.floor(seconds * 7 / 8));
  return seconds;
}

export async function checkIndependentLifecycle(t) {
  const trace = [];
  const observe = (direction, packet) => {
    if (!packet || trace.length >= 40) return;
    assert(packet.validChecksum, "observed DHCP UDP checksum");
    trace.push({direction,type:packet.type,xid:packet.xid,current:packet.current.join("."),
      source:packet.source,target:packet.target,validChecksum:packet.validChecksum,
      clientId:packet.clientId,hardware:packet.hardware,
      address:packet.address.join("."),broadcast:packet.broadcast});
  };
  const dir = await mkdtemp("/tmp/openlepus-lifecycle-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const device = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {
    radios:0, dhcpCounts:true,
    onLine(line) { if (line.startsWith("dhcp counts ")) t.diagnostic(line); },
  });
  await device.expect(/^routing ready wan=eth1 lan=eth0$/);
  const path = dir + "/lan";
  // Socket callbacks run outside the test promise. Propagate a bad frame
  // to the active wait so that normal guest and socket teardown runs.
  const failure = Promise.withResolvers();
  const wait = operation => Promise.race([failure.promise, operation]);
  const router = createConnection(path);
  const peers = new Set();
  const listener = createServer(peer => {
    peers.add(peer);
    peer.once("close", () => peers.delete(peer));
    frames(peer, failure, frame => {
      const packet = dhcp(frame);
      observe("client", packet);
      if (packet?.from === 68) {
        if (packet.type === 1) discoveries++;
        if (packet.type === 3 && !packet.current.equals(Buffer.alloc(4))) {
          assert.deepEqual(packet.current, address);
          assert(!packet.options.has(50) && !packet.options.has(54));
          if (packet.broadcast) rebindings++;
          else renewals++;
        }
      }
      router.write(frame);
    });
  });
  listener.on("error", failure.reject);
  t.after(() => {
    listener.close();
    for (const peer of peers) peer.destroy();
    router.destroy();
    t.diagnostic(JSON.stringify({trace,acknowledgements,discoveries,renewals,rebindings,withheld}));
  });
  let acknowledgements = 0, discoveries = 0, renewals = 0, rebindings = 0;
  let silent = false, withheld = 0, address;
  const grants = [];
  frames(router, failure, frame => {
    const packet = dhcp(frame);
    observe(silent ? "withheld" : "server", packet);
    if (packet?.from === 67 && silent) {
      withheld++;
      return;
    }
    if (packet?.from === 67 && packet.type === 5) {
      const seconds = grantSeconds(packet.options);
      address ??= Buffer.from(packet.address);
      assert.deepEqual(packet.address, address);
      grants.push({seconds, xid:packet.xid, address:address.join("."),
        renewal:packet.options.get(58)?.readUInt32BE() ?? null,
        rebinding:packet.options.get(59)?.readUInt32BE() ?? null});
      if (++acknowledgements === 2) {
        assert(renewals > 0, "the second ACK must follow an automatic renewal");
        silent = true;
      }
    }
    for (const peer of peers) peer.write(frame);
  });
  await wait(once(router, "connect"));
  listener.listen(dir + "/peer");
  await wait(once(listener, "listening"));
  const client = boot(t, dir, "lease", [["peer","03:02"]], undefined, {
    radios:0, leaseLifecycle:true,
  });
  await wait(client.expect(/^lifecycle bound addressed=true at_ms=\d+$/));
  const renewed = await wait(client.expect(/^lifecycle renew addressed=true at_ms=(\d+)$/, 30000));
  assert.equal(acknowledgements, 2);
  const expired = await wait(client.expect(/^lifecycle deconfig addressed=false at_ms=(\d+)$/, 50000));
  // udhcpc uses integer monotonic seconds; callbacks can straddle a second.
  const lifetimeMs = Number(expired[1]) - Number(renewed[1]);
  const promisedMs = grants[1].seconds * 1000;
  assert(lifetimeMs >= promisedMs - 1000 && lifetimeMs < promisedMs + 5000, "the address remained bound through the lease, not just an early retry cutoff");
  assert(renewals >= 2, "the real client renewed automatically before and during silence");
  assert(rebindings > 0, "the real client broadcast a rebinding request");
  assert(withheld > 0, "the server continued responding while the link withheld DHCP replies");
  silent = false;
  await wait(client.expect(/^lifecycle bound addressed=true at_ms=\d+$/, 15000));
  assert(discoveries >= 2, "expiry caused a new discovery");
  assert.equal(acknowledgements, 3);
  assert.notEqual(grants[0].xid, grants[2].xid, "recovery is a new acquisition");
  t.diagnostic(JSON.stringify({client:"BusyBox udhcpc", requested:40, lifetimeMs, grants,
    discoveries, renewals, rebindings, withheld, expiredAddressRemoved:true}));
}
