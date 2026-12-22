import assert from "node:assert/strict";
import test from "node:test";
import { PassThrough } from "node:stream";
import { setTimeout as sleep } from "node:timers/promises";
import { checkDhcp, checkOccupied } from "./dhcp-cases.mjs";
import { ACK, DISCOVER, OFFER, REQUEST, client, openDhcp } from "./dhcp-client.mjs";
import { nativeDhcp } from "./router-lab.mjs";
import { serviceLan } from "./service-client.mjs";
import { checkIndependentLifecycle, frames, grantSeconds } from "./dhcp-lifecycle.mjs";

test("ACK timers use the whole seconds left at delivery", () => {
  const word = value => {
    const bytes = Buffer.alloc(4);
    bytes.writeUInt32BE(value);
    return bytes;
  };
  for (const [lease, t1, t2] of [[40, 20, 35], [39, 19, 34]]) {
    const options = new Map([[51, word(lease)]]);
    assert.equal(grantSeconds(options), lease);
    options.set(58, word(t1));
    options.set(59, word(t2));
    assert.equal(grantSeconds(options), lease);
    for (const code of [58, 59]) {
      assert.throws(() => grantSeconds(new Map(options).set(code, word(lease))));
    }
  }
  for (const lease of [0, 38, 41]) {
    assert.throws(() => grantSeconds(new Map([[51, word(lease)]])), /unexpected ACK lease/);
  }
  assert.throws(() => grantSeconds(new Map()), /unexpected ACK lease/);
});

test("a frame assertion rejects the lifecycle wait and closes its stream", async () => {
  const socket = new PassThrough();
  const failure = Promise.withResolvers();
  const rejected = assert.rejects(failure.promise, /unexpected ACK lease/);
  frames(socket, failure, () => grantSeconds(new Map()));
  const packet = Buffer.alloc(18);
  packet.writeUInt32BE(14);
  socket.write(packet.subarray(0, 3));
  assert(!socket.destroyed);
  socket.write(packet.subarray(3));
  await rejected;
  assert(socket.destroyed);
});

test("an independent LAN client renews, rebinds, expires and recovers", {
  skip:!nativeDhcp, timeout:120000,
}, checkIndependentLifecycle);

test("isolated DHCPv4 lifecycle, delivery and allocation", {timeout:90000}, async t => {
  const {path, scope} = await serviceLan(t, true);
  await checkDhcp(t, path, scope);
});

test("avoid an occupied address on the LAN and renew after exhaustion", {
  skip:!nativeDhcp, timeout:60000,
}, async t => {
  const {path, scope} = await serviceLan(t, true);
  await checkOccupied(t, path, scope);
});

test("a short lease can renew while new clients wait for checks", {
  skip:!nativeDhcp, timeout:60000,
}, async t => {
  const {path, scope} = await serviceLan(t);
  const link = await openDhcp(t, path, scope);
  const peer = client(1);
  const {address} = await link.bind(peer, {seconds:8});
  await sleep(4000);
  // Serial 100 ms checks would delay this renewal past the original
  // expiry. New clients can retry, but the existing lease must survive.
  const pending = new Map();
  for (let n = 2; n <= 46; n++) {
    const req = link.send(client(n), DISCOVER, {flag:true});
    pending.set(req.xid, req);
  }
  const renew = link.send(peer, REQUEST, {ciaddr:address, unicast:true});
  const offered = new Set([address.readUInt32BE()]);
  for (;;) {
    const packet = await link.take(4000);
    assert(packet, "renewal was starved by new clients");
    assert.equal(packet.port, 67);
    const xid = packet.data.readUInt32BE(4);
    if (xid === renew.xid) {
      assert.deepEqual(link.verify(renew, packet, ACK), address);
      t.diagnostic("renewal behind 45 DISCOVERs in " + (performance.now() - renew.sentAt).toFixed(1) + " ms");
      break;
    }
    assert(pending.has(xid), "unexpected or duplicate offer");
    const ip = link.verify(pending.get(xid), packet, OFFER).readUInt32BE();
    assert(!offered.has(ip), "address already assigned or offered");
    offered.add(ip);
    pending.delete(xid);
  }
});
