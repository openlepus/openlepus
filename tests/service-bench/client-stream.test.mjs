import assert from "node:assert/strict";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:net";
import test from "node:test";
import { query } from "../e2e/dns-wire.mjs";
import { client, DISCOVER, openDhcp, REQUEST, shareLan } from "../e2e/dhcp-client.mjs";
import { clientChecks, repairMetrics } from "./client-metrics.mjs";

test("repair times follow replies, including a reordered success across exit", () => {
  // The request at 125 ms completes after the replacement has answered.
  // The request at 500 ms completes before the one sent at 375 ms.
  const probes = [[-5,-1],[0,10],[125,600],[250,null],[375,550],[500,505]];
  assert.deepEqual(repairMetrics(probes,300,500), {
    sent:6, completed:5, late:0, noReply:1, probesMs:probes,
    firstMissingToSuccessMs:255, lastGoodToSuccessMs:495, afterExitUntilSuccessMs:205,
  });
});

test("only the loss window at exit measures this repair", () => {
  const probes = [[-4,-1],[0,null],[125,132],[250,750.001],[375,null],[500,509]];
  const result = repairMetrics(probes,300,500);
  assert.equal(result.noReply,2);
  assert.equal(result.late,1);
  assert.equal(result.completed,3);
  assert.equal(result.firstMissingToSuccessMs,259);
  assert.equal(result.lastGoodToSuccessMs,377);
  assert.equal(result.afterExitUntilSuccessMs,209);
  const noGap = repairMetrics([[-4,-1],[0,null],[125,132],[250.123,750.123]],200,500);
  assert.equal(noGap.noReply,1);
  assert.equal(noGap.late,0);
  assert.equal(noGap.firstMissingToSuccessMs,null);
  assert.equal(noGap.lastGoodToSuccessMs,null);
  assert.throws(() => repairMetrics([[-4,-1],[125,null]],100,500), /missing post-exit/);
  assert.throws(() => repairMetrics([[-4,-1],[250,260],[125,null]],100,500), /send order/);
});

test("completed measurements distinguish missed controls and occupied offers", () => {
  const ok = {rcode:0,us:1200,beforeRelease:true};
  const batch = (local,warm) => ({control:{local,warm}});
  const claim = {occupiedOffered:false,arps:0,echoes:1,offerUs:3000000};
  const good = {single:batch(ok,ok),burst:batch(ok,ok),claim};
  const bad = {
    single:batch({...ok,us:500000,beforeRelease:false},{rcode:2,us:800,beforeRelease:true}),
    burst:batch({timeout:true},{...ok,us:500001,beforeRelease:false}),
    claim:{occupiedOffered:true,arps:1,echoes:0,offerUs:1300},
  };
  const report = clientChecks([good,bad],2);
  assert(report.measurementComplete);
  assert.deepEqual(report.checks,{
    bothControlsBeforeRelease:false, localDnsWithin500ms:false, avoidedOccupiedAddress:false,
  });
  assert.equal(report.controls.single.local.okAfterRelease,1);
  assert.equal(report.controls.single.local.within500ms,2);
  assert.equal(report.controls.single.warm.error,1);
  assert.equal(report.controls.burst.warm.within500ms,1);
  assert.equal(report.controls.burst.local.noReply,1);
  assert.deepEqual(report.occupied,{
    observed:2,occupiedOffered:1,arps:1,echoes:1,offerUs:[3000000,1300],
  });
  const partial = clientChecks([good],2);
  assert.equal(partial.measurementComplete,false);
  assert(Object.values(partial.checks).every(value => value === null));
  assert(Object.values(clientChecks([],1).checks).every(value => value === null));
  assert(Object.values(clientChecks([bad],2).checks).every(value => value === false));
  assert(Object.values(clientChecks([good],1).checks).every(value => value === true));
});

// This checks stream framing and dispatch only. The ARM64 tests validate
// complete replies against the actual DHCP and DNS implementations.
test("stopping a guest closes the shared LAN with an unread DHCP frame", {timeout:5000}, async t=>{
  const root = await mkdtemp("/tmp/ol-lan-stop-");
  const stop = new AbortController();
  const listener = createServer().listen(root + "/switch");
  t.after(() => {
    stop.abort();
    listener.close();
    return rm(root, {recursive:true, force:true});
  });
  await once(listener, "listening");
  const connected = once(listener, "connection");
  const peer = client(1), stopping = stop.signal;
  await shareLan({stopping}, root, peer.mac);
  const [router] = await connected;
  t.after(() => router.destroy());
  const link = await openDhcp(t, root + "/peer", {
    stopping, server:Buffer.from([10,42,0,1]), mac:Buffer.from("525400000201","hex"),
  });
  link.send(peer, DISCOVER);
  await once(router, "data");
  // Leave the second frame queued on the peer as the guest stops.
  const disconnected = once(router, "end");
  link.send(peer, DISCOVER);
  stop.abort();
  await disconnected;
});

test("the private stream retains delayed, reordered and coalesced replies", {timeout:5000}, async t=>{
  const root = await mkdtemp("/tmp/ol-x13-framing-");
  t.after(()=>rm(root,{recursive:true,force:true}));
  const path = root+"/link";
  const listener = createServer().listen(path);
  t.after(()=>listener.close());
  await once(listener,"listening");
  const connection = once(listener,"connection");
  const scope = {server:Buffer.from([10,42,0,1]),mac:Buffer.from("525400000201","hex")};
  const link = await openDhcp(t,path,scope);
  const [socket] = await connection;
  t.after(()=>socket.destroy());
  const c = client(1), ip = Buffer.from([10,42,0,100]);
  const first = query("a.example"), last = query("b.example");
  link.sendDns(c,ip,first);
  const renew = link.send(c,REQUEST,{ciaddr:ip,unicast:true});
  link.sendDns(c,ip,last);
  const frames=[];
  let data = Buffer.alloc(0);
  while (frames.length<3) {
    const [chunk] = await once(socket,"data");
    data = Buffer.concat([data,chunk]);
    while (data.length>=4 && data.length>=4+data.readUInt32BE()) {
      const end = data.readUInt32BE()+4;
      const frame = Buffer.from(data.subarray(0,end));
      data = data.subarray(end);
      const from = frame.readUInt16BE(38);
      frame.writeUInt16BE(frame.readUInt16BE(40),38);
      frame.writeUInt16BE(from,40);
      frame.set(c.mac,4);
      frame.set(scope.mac,10);
      frame.set(scope.server,30);
      frame.set(ip,34);
      frames.push(frame);
    }
  }
  const joined = Buffer.concat(frames.reverse());
  socket.write(joined.subarray(0,3));
  assert.equal(await link.take(10),undefined);
  socket.write(joined.subarray(3));
  const a = await link.take(1000), b = await link.take(1000), c2 = await link.take(1000);
  assert.deepEqual([a.port,b.port,c2.port],[53,67,53]);
  assert.deepEqual(a.data,last);
  assert.equal(b.data.readUInt32BE(4),renew.xid);
  assert.deepEqual(c2.data,first);
  assert.equal(await link.take(10),undefined);
});
