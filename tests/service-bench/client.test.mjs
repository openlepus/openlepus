import assert from "node:assert/strict";
import { writeFile } from "node:fs/promises";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { dnsCommand } from "../e2e/controller.mjs";
import { servicesProfile } from "../e2e/router-lab.mjs";
import { query, TXT } from "../e2e/dns-wire.mjs";
import { ACK, client, DISCOVER, OFFER, REQUEST } from "../e2e/dhcp-client.mjs";
import { clientLab, checkAnswer, questions } from "./client-lab.mjs";
import { repairMetrics } from "./client-metrics.mjs";

const now = () => performance.now();
const us = ms => Math.round(ms * 1000);
const toMs = t => Number(t.toFixed(3));
const count = Number(process.env.OPENLEPUS_CLIENT_COUNT ?? 2);
assert(Number.isInteger(count) && count >= 2 && count <= 20);
const local = () => query("ready.openlepus.test", TXT);
let serial = 0x1100;

// Disjoint transaction IDs for local TXT and external queries.
function external(index) {
  const packet = Buffer.from([0,0, 1,0, 0,1, 0,0, 0,0, 0,0, ...questions[index]]);
  packet.writeUInt16BE(++serial);
  return packet;
}

function check(packet, expected, peer) {
  assert.deepEqual(packet.destination, peer.client.mac);
  assert.deepEqual(packet.target, peer.address);
  const data = packet.data;
  assert.deepEqual(data.subarray(0,2), expected.subarray(0,2));
  assert.deepEqual(data.subarray(12,expected.length), expected.subarray(12));
  assert.equal(data.readUInt16BE(4), 1);
  assert.equal(data.readUInt16BE(2) & 0xfa00, 0x8000);
  return data[3] & 15;
}

// One outstanding transaction. Preserve fixed order for each matched boot.
async function routine(link, wan, scope) {
  const rows = [], peers = [];
  for (let i = 0; i < count; i++) {
    const peer = client(i + 1);
    const discover = link.send(peer, DISCOVER, {flag:true});
    const requested = await link.reply(discover, OFFER);
    const offer = now();
    const req = link.send(peer, REQUEST, {...discover, requested, selected:scope.server});
    const address = await link.reply(req, ACK);
    const ack = now();
    assert(!peers.some(p => p.address.equals(address)));
    await link.resolve(peer, address);
    const arp = now();
    peers.push({client:peer, address});
    rows.push({
      discover_offer:us(offer - discover.sentAt), discover_ack:us(ack - discover.sentAt),
      request_ack:us(ack - req.sentAt), discover_arp:us(arp - discover.sentAt),
    });
  }
  for (const [i, peer] of peers.entries()) {
    const req = link.send(peer.client, REQUEST, {ciaddr:peer.address, unicast:true});
    await link.reply(req, ACK);
    rows[i].renew = us(now() - req.sentAt);
  }
  for (const phase of ["cold", "warm"]) {
    for (let i = 0; i < count; i++) {
      const peer = peers[(i + Number(phase === "warm")) % 2];
      const q = external(i);
      const start = now();
      const data = await link.dns(peer.client, peer.address, q);
      rows[i][phase] = us(now() - start);
      checkAnswer(data, q, i);
      assert.equal(wan.forwards[i], 1, phase + " upstream count");
    }
  }
  return {peers, rows};
}

// Hold either one miss or 40 misses at the upstream. The controls are a
// previously cached answer and a local TXT. The client and upstream peaks
// are observations at those endpoints, not internal server queue lengths.
async function delayed(link, wan, peer, width) {
  const deadline = 2000, grace = 500;
  const indices = width===1 ? [61] : Array.from({length:40},(_,i)=>20+i);
  const pending = new Map(), failures = {};
  let submitted=0, ok=0, error=0, late=0, peak=0, release, lastSent;
  const control = {};
  function send(index,key) {
    const q = index===null ? local() : external(index);
    lastSent = now();
    pending.set(q.readUInt16BE(),{q,index,key,sent:lastSent});
    if (!key) submitted++;
    peak = Math.max(peak,pending.size);
    link.sendDns(peer.client, peer.address, q);
  }
  const batch = wan.hold(indices,()=>{
    release = setTimeout(()=>wan.release(),350);
    send(null,"local");
    send(0,"warm");
  });
  for (const i of indices) send(i);
  // Controls are submitted only on the first upstream arrival. Give
  // even the last request its full observation interval.
  while (now()-lastSent < deadline+grace) {
    if (!pending.size && batch.released!==null) break;
    const packet = await link.take(10);
    if (!packet) continue;
    assert.equal(packet.port,53);
    const id = packet.data.readUInt16BE();
    const item = pending.get(id);
    assert(item,"unknown or duplicate answer");
    pending.delete(id);
    const elapsed = us(now()-item.sent);
    const code = check(packet,item.q,peer);
    if (code===0) checkAnswer(packet.data,item.q,item.index);
    if (item.key) {
      control[item.key] = {rcode:code,us:elapsed,beforeRelease:batch.released===null};
    } else if (elapsed > deadline*1000) late++;
    else if (code===0) ok++;
    else {
      error++;
      failures[code]=(failures[code] ?? 0)+1;
    }
  }
  clearTimeout(release);
  assert(batch.released!==null);
  const noReply = [...pending.values()].filter(item=>!item.key).length;
  assert.equal(ok+error+late+noReply,submitted);
  assert.equal(wan.forwards[0],1);
  for (const key of ["local","warm"]) control[key] ??= {timeout:true};
  const post = width===1 ? 62 : 60;
  const unseen = external(post);
  checkAnswer(await link.dns(peer.client,peer.address,unseen),unseen,post);
  assert.equal(wan.forwards[post],1);
  return {sent:submitted,received:ok+error+late,completed:ok+error,ok,error,
    deadlineMs:deadline,graceMs:grace,timeout:late+noReply,late,noReply,failures,control,
    clientPeakIncludingControls:peak,upstreamPeak:batch.peak,serverQueuePeak:null,
    forwarded:indices.reduce((a,i)=>a+wan.forwards[i],0),
    heldMs:toMs(batch.released-batch.started),freshAfterward:true};
}

async function owners(router) {
  const dns = (await dnsCommand(router,"dns-status")).lan;
  const dhcp = (await dnsCommand(router,"dhcp-status")).lan;
  assert(+dns>1 && +dhcp>1);
  assert.equal(dns===dhcp,servicesProfile==="combined");
  return {dns,dhcp};
}

// Send real TXT and renewal requests on the same 125 ms cadence while an
// existing lab action stops exactly one worker. Keep transaction identities
// through late delivery. Distinguish no reply from a slow reply.
async function repair(router,link,peer,role) {
  const before = await owners(router);
  const stride=125, deadline=500;
  const start = now(), samples = {dns:[],dhcp:[]}, pending = new Map();
  function probe() {
    const q = local();
    const dns = {start:now()-start};
    samples.dns.push(dns);
    pending.set(q.readUInt16BE(),{dns,q});
    link.sendDns(peer.client,peer.address,q);
    const req = link.send(peer.client,REQUEST,{ciaddr:peer.address,unicast:true});
    const dhcp = {start:req.sentAt-start};
    samples.dhcp.push(dhcp);
    pending.set(req.xid,{dhcp,req});
  }
  async function collect(until) {
    while (now()<until && pending.size) {
      const packet = await link.take(Math.max(1,Math.ceil(until-now())));
      if (!packet) break;
      const end = now()-start;
      const id = packet.port===53 ? packet.data.readUInt16BE() : packet.data.readUInt32BE(4);
      const item = pending.get(id);
      assert(item,"unexpected service probe");
      pending.delete(id);
      if (packet.port===53) {
        assert.equal(check(packet,item.q,peer),0);
        checkAnswer(packet.data,item.q,null);
        item.dns.end = end;
      } else {
        assert.equal(packet.port,67);
        link.verify(item.req,packet,ACK);
        item.dhcp.end = end;
      }
    }
  }
  probe();
  await collect(start+deadline);
  assert.equal(pending.size,0,"healthy baseline");
  const command = now()-start;
  let stopped;
  const stop = dnsCommand(router,"stop-lan-"+role).then(()=>{stopped=now()-start;});
  const valid = row => row.end !== undefined && row.end - row.start <= deadline;
  const recovered = list=>stopped!==undefined && list.some(s=>s.start>=stopped && valid(s));
  while (now()-start<30000 && !Object.values(samples).every(recovered)) {
    const until = now()+stride;
    probe();
    await collect(until);
    if (now()<until) await delay(until-now());
  }
  await stop;
  assert(Object.values(samples).every(recovered),"no verified recovery");
  await collect(now()+deadline);
  const after = await owners(router);
  const exitAcknowledgedMs = toMs(stopped-command);
  const result = {};
  for (const [name,list] of Object.entries(samples)) {
    assert(valid(list[0]), name + " missing healthy baseline");
    assert.equal(before[name]!==after[name], role===name || servicesProfile==="combined");
    const probesMs = list.map(row=>[toMs(row.start-command),row.end===undefined ? null : toMs(row.end-command)]);
    result[name] = repairMetrics(probesMs,exitAcknowledgedMs,deadline);
  }
  return {role,before,after,deadlineMs:deadline,strideMs:stride,exitAcknowledgedMs,observed:result};
}

// Offer-only. The static occupant owns a private address in the pool
// unknown to DHCP. The challenger never REQUESTs or configures that IP.
async function occupied(link,scope,peers) {
  const address = Buffer.from(scope.last);
  while (peers.some(p=>p.address.equals(address))) address[3]--;
  assert(address.compare(scope.first)>=0);
  const occupant = client(240);
  await link.resolve(occupant,address);
  // Count probes only during the challenge. The router may already
  // know the peer's MAC from ARP setup.
  scope.occupant = {client:occupant,address,arps:0,echoes:0};
  const d = link.send(client(241),DISCOVER,{flag:true,requested:address});
  const offered = await link.reply(d,OFFER);
  const {arps,echoes} = scope.occupant;
  return {requested:address.join("."),offered:offered.join("."),
    occupiedOffered:address.equals(offered),arps,echoes,offerUs:us(now()-d.sentAt)};
}

test(servicesProfile + " wired client transactions and repair", {timeout:360000}, async t => {
  const {router, wan, scope, link} = await clientLab(t);
  const {peers,rows} = await routine(link,wan,scope);
  const single = await delayed(link,wan,peers[1],1);
  const burst = await delayed(link,wan,peers[1],40);
  const repairs = [];
  for (const role of ["dns","dhcp"]) {
    const event = await repair(router,link,peers[0],role);
    const before = wan.forwards[0];
    const packet = external(0);
    checkAnswer(await link.dns(peers[0].client,peers[0].address,packet),packet,0);
    event.previouslyCachedForwards = wan.forwards[0]-before;
    repairs.push(event);
  }
  const claim = await occupied(link,scope,peers);
  const report = {profile:servicesProfile, vcpu:1, ramMiB:256, latencyUs:rows, single, burst, repairs, claim};
  const capture = process.env.OPENLEPUS_CLIENT_CAPTURE;
  if (capture) {
    assert.match(capture, /^[A-Za-z0-9_-]+\/[0-9]+-[a-z]+$/);
    const path = new URL("./_build/clients/" + capture + ".json", import.meta.url);
    await writeFile(path, JSON.stringify(report, null, 2) + "\n", {flag:"wx", mode:0o600});
  } else {
    t.diagnostic(JSON.stringify(report));
  }
});
