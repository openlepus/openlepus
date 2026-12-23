import assert from "node:assert/strict";
import { writeFile } from "node:fs/promises";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { dnsCommand } from "../service-layouts/lab/controller.mjs";
import { servicesProfile } from "../service-layouts/lab/router-lab.mjs";
import { query, TXT } from "../service-layouts/lab/dns-wire.mjs";
import { ACK, client, DISCOVER, OFFER, REQUEST } from "../service-layouts/lab/dhcp-client.mjs";
import { clientLab, checkAnswer, lanPss, questions } from "./client-lab.mjs";
import { repairMetrics, sustainedBatches } from "./client-metrics.mjs";

const now = () => performance.now();
const us = ms => Math.round(ms * 1000);
const toMs = t => Number(t.toFixed(3));
const count = Number(process.env.OPENLEPUS_CLIENT_COUNT ?? 2);
const overload = process.env.OPENLEPUS_CLIENT_LOAD === "overload";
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
    assert(!scope.relayAddress?.equals(address));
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

// Start both probes during the hold. Keep their completion times independent.
async function management(page, router, batch) {
  const start = now();
  const http = page.evaluate(async () => {
    const response = await fetch("/api/v1/system", {cache:"no-store",signal:AbortSignal.timeout(2000)});
    return response.ok && Boolean((await response.json()).hostname);
  }).catch(()=>false).then(ok=>({ok,us:us(now()-start),beforeRelease:batch.released===null}));
  let pssBeforeRelease = false;
  const pss = await lanPss(router, () => { pssBeforeRelease = batch.released === null; });
  return {pss,pssBeforeRelease,management:await http};
}

// Hold distinct misses at the upstream. The controls are a
// previously cached answer and a local TXT. The client and upstream peaks
// are observations at those endpoints, not internal server queue lengths.
async function delayed({link,wan,page,router}, peer, width, first, warm=0) {
  const deadline = 2000, grace = 500;
  const indices = Array.from({length:width},(_,i)=>first+i);
  const cached = wan.forwards[warm];
  assert(cached > 0 && indices.every(i=>wan.forwards[i]===0));
  const pending = new Map(), failures = {};
  let submitted=0, ok=0, error=0, late=0, peak=0, release, lastSent, probe;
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
    send(warm,"warm");
    if (page) probe = management(page,router,batch).catch(cause=>({cause}));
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
  assert.equal(wan.forwards[warm],cached);
  for (const key of ["local","warm"]) control[key] ??= {timeout:true};
  const post = first+width;
  const unseen = external(post);
  checkAnswer(await link.dns(peer.client,peer.address,unseen),unseen,post);
  assert.equal(wan.forwards[post],1);
  const observed = await probe;
  if (observed?.cause) throw observed.cause;
  return {...observed,sent:submitted,received:ok+error+late,completed:ok+error,ok,error,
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
  while (scope.relayAddress?.equals(address) || peers.some(p=>p.address.equals(address))) address[3]--;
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
  const lab = overload ? await clientLab(t,questions.length,count) : await clientLab(t);
  const {router, wan, scope, link, page} = lab;
  const {peers,rows} = await routine(link,wan,scope);
  const load = overload ? {before:await lanPss(router),sustained:[],recovered:[]} : undefined;
  const single = await delayed(lab,peers[1],1,61);
  if (load) load.boundary = await delayed(lab,peers[1],32,63);
  const burst = await delayed(lab,peers[1],40,20);
  async function counters(forwarded) {
    if (servicesProfile === "split") return null;
    // Synchronize on the final successful upstream exchange, independently
    // of how many rejections reached the client before its deadline.
    const until = now()+15000;
    let sample;
    do {
      sample = await page.evaluate(() => {
        if (!document.querySelector('#status[data-state="fresh"]')) return null;
        const count = metric => {
          const text = document.getElementById("dns-wired-"+metric)?.textContent;
          return /^\d+$/.test(text) ? Number(text) : null;
        };
        return {forwarded:count("forwarded"),capacity:count("capacity-rejections"),servfail:count("servfail")};
      });
      if (sample?.forwarded===forwarded) return sample;
      await delay(200);
    } while (now()<until);
    return null;
  }
  let first = 96;
  if (load) {
    // The fresh post-release answer becomes the next control, so eviction
    // of old entries cannot turn a warm probe into an unintended miss.
    const start = now();
    for (let i=0;i<sustainedBatches;i++,first+=41) {
      load.sustained.push(await delayed(lab,peers[1],40,first,i===0 ? 60 : first-1));
    }
    load.sustainedMs = toMs(now()-start);
    load.counters = await counters(wan.forwards.reduce((n,value)=>n+value,0));
    load.drained = await lanPss(router);
    assert.equal(load.before.dns,load.drained.dns);
    // The sustained workload may have evicted the original repair control.
    const q = external(0);
    checkAnswer(await link.dns(peers[0].client,peers[0].address,q),q,0);
  }
  const repairs = [];
  for (const role of load ? ["dns","dns","dhcp"] : ["dns","dhcp"]) {
    const event = await repair(router,link,peers[0],role);
    const before = wan.forwards[0];
    const packet = external(0);
    checkAnswer(await link.dns(peers[0].client,peers[0].address,packet),packet,0);
    event.previouslyCachedForwards = wan.forwards[0]-before;
    repairs.push(event);
    if (load && role==="dns") {
      assert.equal(event.previouslyCachedForwards,1);
      // Observe the reset before two replacements can report equal totals.
      const reset = await counters(1);
      const held = await delayed(lab,peers[1],32,first);
      load.recovered.push({...held,reset,counters:await counters(1+held.forwarded+1)});
      first+=33;
    }
  }
  if (load) load.after = await lanPss(router);
  const claim = await occupied(link,scope,peers);
  const report = {profile:servicesProfile, vcpu:1, ramMiB:256, latencyUs:rows, single, burst, repairs, claim, load};
  const capture = process.env.OPENLEPUS_CLIENT_CAPTURE;
  if (capture) {
    assert.match(capture, /^[A-Za-z0-9_-]+\/[0-9]+-[a-z]+$/);
    const path = new URL("./_build/clients/" + capture + ".json", import.meta.url);
    await writeFile(path, JSON.stringify(report, null, 2) + "\n", {flag:"wx", mode:0o600});
  } else {
    t.diagnostic(JSON.stringify(report));
  }
});
