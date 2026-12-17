import assert from "node:assert/strict";
import { setTimeout as sleep } from "node:timers/promises";
import { ACK, DECLINE, DISCOVER, INFORM, NAK, OFFER, RELEASE, REQUEST, client, openDhcp } from "./dhcp-client.mjs";

// A static peer answers ordinary ARP on the isolated link. Inspect the
// OFFER before sending REQUEST. Never accept the occupied address, even
// when running this check against a build with no conflict protection.
export async function checkOccupied(t, path, scope) {
  const {first, last, server, mac} = scope;
  assert.equal(last.readUInt32BE() - first.readUInt32BE(), 3);
  const owner = client(240), newcomer = client(241, 255);
  let checks = 0;
  const link = await openDhcp(t, path, scope, frame => {
    if (frame.readUInt16BE(12) === 0x0806 && frame.readUInt16BE(20) === 1 &&
        frame.subarray(6,12).equals(mac) && frame.subarray(38,42).equals(first)) {
      checks++;
    }
  });
  await link.resolve(owner, first);
  const discover = link.send(newcomer, DISCOVER, {flag:true, requested:first});
  const alternative = await link.reply(discover, OFFER);
  t.diagnostic("occupied candidate to OFFER " + (performance.now() - discover.sentAt).toFixed(1) + " ms");
  assert(!alternative.equals(first), "offered the static peer's address");
  assert(checks > 0, "no address check observed for the requested address");
  const select = link.send(newcomer, REQUEST, {...discover, selected:server, requested:alternative});
  await link.reply(select, ACK);
  await link.resolve(newcomer, alternative);
  const used = new Set([first, alternative].map(a => a.readUInt32BE()));
  for (const n of [242,243]) {
    const peer = client(n);
    const offer = link.send(peer, DISCOVER, {flag:true});
    const address = await link.reply(offer, OFFER);
    assert(!used.has(address.readUInt32BE()), "address already in use");
    used.add(address.readUInt32BE());
    await link.reply(link.send(peer, REQUEST, {...offer, selected:server, requested:address}), ACK);
  }
  link.send(client(244), DISCOVER, {flag:true, requested:first});
  await link.quiet();
  const renew = link.send(newcomer, REQUEST, {ciaddr:alternative, unicast:true});
  assert.deepEqual(await link.reply(renew, ACK), alternative);
  await link.resolve(owner, first);
  t.diagnostic("renewal after exhaustion and static access both succeeded");
}

// Reuse this entry point on any isolated QEMU link with four free leases.
// The caller supplies the guest and its scope. No Linux or UI fixtures here.
export async function checkDhcp(t, path, scope) {
  const {server, first, last, spare, reference} = scope;
  assert.equal(last.readUInt32BE() - first.readUInt32BE(), 3);
  const {send, resend, reply, resolve, bind, forget, quiet, batch} = await openDhcp(t, path, scope);
  const wrong = Buffer.from(first);
  wrong[0] ^= 1;
  const a = client(1), b = client(2,255), c = client(3,0), d = client(4);
  const renew = (peer, ciaddr, unicast = true) =>
    reply(send(peer, REQUEST, {ciaddr, unicast}), ACK);

  send(a, REQUEST, {requested:first, flag:true});
  await quiet(); // Unknown INIT-REBOOT on this subnet.
  const lease = await bind(a);
  const ip = lease.address;
  t.diagnostic("DISCOVER to ACK and ARP " + lease.ms.toFixed(1) + " ms");
  await reply(resend(lease.request), ACK);
  await reply(send(a, REQUEST, {requested:ip, flag:true}), ACK);
  await renew(a, ip);
  await renew(a, ip, false);
  t.diagnostic("SELECTING retry, INIT-REBOOT, renew and rebind");

  await resolve(d, spare);
  await reply(send(d, INFORM, {ciaddr:spare, unicast:true, list:[1,6]}), ACK);
  forget(spare);
  const competing = send(b, DISCOVER, {flag:true});
  const offered = await reply(competing, OFFER);
  send(b, REQUEST, {xid:competing.xid, selected:spare, requested:offered, flag:true});
  await quiet();
  send(a, REQUEST, {invalid:true, flag:true});
  await quiet();
  await renew(a, ip);
  t.diagnostic("INFORM, foreign selection and invalid address length");

  const requests = [send(b, DISCOVER), send(c, DISCOVER, {flag:true})];
  const offers = await batch(requests, OFFER);
  assert.equal(new Set([ip,...offers].map(x => x.readUInt32BE())).size, 3);
  const retry = await reply(resend(requests[0]), OFFER);
  assert.deepEqual(retry, offers[0]);
  const selects = requests.map(({client, xid, flag}, i) =>
    send(client, REQUEST, {xid, flag, requested:offers[i], selected:server}));
  const [ipB, ipC] = await batch(selects, ACK);
  await resolve(b, ipB);
  await resolve(c, ipC);
  t.diagnostic("parallel type 255 and clients without option 61, retransmission and unicast delivery");

  const renewals = [[a,ip],[b,ipB],[c,ipC]];
  const start = performance.now();
  const renewed = await batch(renewals.map(([peer,ciaddr]) =>
    send(peer, REQUEST, {ciaddr, unicast:true})), ACK);
  const elapsed = performance.now() - start;
  assert.deepEqual(renewed, [ip,ipB,ipC]);
  if (scope.timeout) assert(elapsed < scope.timeout);
  t.diagnostic("three concurrent renewals in " + elapsed.toFixed(1) + " ms");

  const sameMac = client(1,255);
  const short = reference ? {} : {seconds:8};
  const fourth = await bind(sameMac, {split:true, ...short});
  assert.equal(new Set([ip,ipB,ipC,fourth.address].map(x => x.readUInt32BE())).size, 4);
  const renewal = {unicast:true, ciaddr:fourth.address};
  const early = send(sameMac, REQUEST, {...renewal, ...short});
  await reply(early, reference ? NAK : ACK);
  if (reference) {
    await reply(send(sameMac, REQUEST, {...renewal, split:true}), ACK);
  } else {
    const extended = send(sameMac, REQUEST, renewal);
    await reply(extended, ACK);
    // The old xid must report the newer lease without shortening it.
    await reply(resend(early), ACK, extended);
  }
  t.diagnostic(reference ? "dnsmasq NAK on unsplit renewal, ACK on original fragments" :
    "RFC 3396 fragments and unsplit renewal identify the same client");

  if (!reference) {
    // RFC 2131 §4.3.5. A statically addressed client needs parameters,
    // even when all four addresses have been assigned.
    await resolve(d, spare);
    await reply(send(d, INFORM, {ciaddr:spare, list:[1,3,6]}), ACK);
    forget(spare);
    t.diagnostic("broadcast INFORM with a full pool, unicast ACK without a lease");
  }
  forget(ipB);
  send(d, DISCOVER, {flag:true, requested:ipB});
  await quiet();
  await renew(a, ip);
  send(c, RELEASE, {ciaddr:ipC, unicast:true, selected:server});
  forget(ipC);
  const large = {...client(7), id:Buffer.alloc(259, 0x61)};
  large.id[0] = 0; // Opaque identifier, split across two option 61 fields.
  if (!reference) {
    assert.deepEqual((await bind(large, {maxSize:1500})).address, ipC);
    send(large, RELEASE, {ciaddr:ipC, unicast:true, selected:server});
    forget(ipC);
  }
  const discover = send(d, DISCOVER, {flag:true, seconds:8});
  assert.deepEqual(await reply(discover, OFFER), ipC);
  const selecting = send(d, REQUEST, {...discover, requested:ipC, selected:server});
  const next = client(5,0);
  const rival = send(next, REQUEST, {requested:ipC, selected:server});
  const retransmit = resend(selecting);
  await reply(selecting, ACK);
  await reply(rival, NAK);
  await reply(retransmit, ACK);
  t.diagnostic("exhaustion with a disconnected client and reuse after RELEASE");

  send(next, DISCOVER, {flag:true});
  await quiet();
  await sleep(reference ? 9000 : 9200);
  if (reference) {
    send(next, DISCOVER, {flag:true});
    await quiet();
    send(d, RELEASE, {ciaddr:ipC, unicast:true, selected:server});
  }
  const holder = reference ? next : large;
  assert.deepEqual((await bind(holder, reference ? {} : {maxSize:1500})).address, ipC);
  t.diagnostic(reference ? "dnsmasq granted 120 s for an 8 s request" : "8 s expiry and address reuse");

  send(holder, DECLINE, {requested:ipC, selected:server});
  forget(ipC);
  const attempt = send(client(6), DISCOVER, {flag:true, requested:ipC});
  if (reference) assert.deepEqual(await reply(attempt, OFFER), ipC);
  else {
    // An ignored DECLINE would re-offer ipC to the same client. An expired
    // fourth lease would let a competitor take it in the same time window.
    send(large, DISCOVER, {flag:true, maxSize:1500});
    send(client(8), DISCOVER, {flag:true, requested:fourth.address});
    await quiet();
    await renew(sameMac, fourth.address);
    t.diagnostic("259-byte identifier RELEASE and DECLINE without option 57, delayed renewal preserved the extended lease");
  }
  await renew(a, ip);
  t.diagnostic(reference ? "dnsmasq re-offered a declined address" : "DECLINE quarantine");

  // After RELEASE, c is unknown to the non-authoritative reference server.
  for (const peer of [c,a,b]) {
    const request = send(peer, REQUEST, {requested:wrong});
    if (reference && peer === c) await quiet();
    else await reply(request, NAK);
  }
  t.diagnostic(reference ? "dnsmasq silent for unknown wrong-subnet client, NAK for known clients" :
    "wrong-subnet NAK for type 1, type 255 and clients without option 61");
}
