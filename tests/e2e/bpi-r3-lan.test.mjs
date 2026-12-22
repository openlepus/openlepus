import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { bootR3, r3Identity, r3Macs } from "./bpi-r3.mjs";
import { ACK, REQUEST, client, openDhcp } from "./dhcp-client.mjs";
import { A, answer, leaseLookups, query, rr } from "./dns-wire.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, subscriptionOnReload, wiredServices } from "./router-lab.mjs";
import { setupCard } from "./setup-card.mjs";
import { initialWired } from "./wired-settings.mjs";

const ip = text => Buffer.from(text.split(".").map(Number));
const server = ip(initialWired.lan), upstream = ip(initialWired.resolver);
const [wanMac, lanMac] = await r3Macs();
const scope = {
  mac:lanMac, server, mask:ip("255.255.255.0"),
  first:ip(initialWired.first), last:ip(initialWired.last), leaseSeconds:3600,
  router:server, dns:server, durable:true, upstream,
};

// A single controlled peer owns the gateway and the resolver. Check both
// the router's own DNS exchange and a client packet routed across the NAT.
async function online(t, dir, lan, peer, address, phase) {
  const gateway = client(21);
  const wan = await openDhcp(t, dir + "/wan", {
    mac:wanMac, server:ip(initialWired.wan), resolver:upstream,
  });
  await wan.resolve(gateway, upstream);
  for (const direct of [false, true]) {
    const name = (direct ? "route." : "resolver.") + phase + ".example";
    const request = query(name);
    const result = {record:rr(A, ip("203.0.113.7"), 0)};
    async function respond() {
      const packet = await wan.take();
      assert(packet, "missing WAN query for " + name);
      assert.deepEqual(packet.destination, gateway.mac);
      if (direct) {
        assert.equal(packet.ttl, 63, "the router must forward the client's IPv4 packet");
        assert.deepEqual(packet.data, request);
      } else {
        // The forwarder chooses its own upstream ID.
        assert.deepEqual(packet.data.subarray(2), request.subarray(2));
      }
      wan.replyDns(gateway, packet, answer(packet.data, result));
    }
    const [reply] = await Promise.all([
      lan.dns(peer, address, request, direct ? upstream : server), respond(),
    ]);
    assert.deepEqual(reply, answer(request, result), name);
  }
  await wan.disconnect();
}

// Only live frames on this connection can satisfy an in-flight setting
// change. A new snapshot after a disconnect cannot stand in for a push.
async function pushed(feed, matches) {
  const {payload} = await feed.waitForFrame({
    timeout:30000,
    predicate: ({payload}) => {
      const {type, data} = JSON.parse(payload);
      const network = data?.["network.status"];
      return type === "update" && network && matches(network);
    },
  });
  return JSON.parse(payload).data["network.status"];
}

test("BPI-R3 serves the LAN through WAN loss, reconnection and a cold boot", {timeout:480000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-r3-lan-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = await bootR3(t, dir, {wan:true, staticWan:true});
  const lan = await openDhcp(t, dir + "/lan", scope);
  const peer = client(10, 255), hostname = "Desk";
  const {address} = await lan.bind(peer, {hostname});
  const name = "desk.lan.test";
  await leaseLookups(lan, peer, address).expect(name, address);
  await online(t, dir, lan, peer, address, "first");

  // No peer is attached now. A new external question must fail without
  // interrupting a unicast DHCP renewal or local lease lookup.
  const offline = query("offline.example");
  assert.deepEqual(await lan.dns(peer, address, offline), answer(offline, {code:2}));
  const renew = lan.send(peer, REQUEST, {ciaddr:address, hostname, unicast:true});
  assert.deepEqual(await lan.reply(renew, ACK), address);
  await leaseLookups(lan, peer, address).expect(name, address);
  await online(t, dir, lan, peer, address, "reconnected");
  await lan.quiet();
  await router.stop();

  // No DORA or new hostname can create the evidence for the restored lease.
  const second = await bootR3(t, dir);
  const restored = await openDhcp(t, dir + "/lan", scope);
  await restored.resolve(peer, address);
  await leaseLookups(restored, peer, address).expect(name, address);
  const returning = restored.send(peer, REQUEST, {requested:address, flag:true});
  assert.deepEqual(await restored.reply(returning, ACK), address);
  await restored.quiet();
  await second.stop();

  const card = setupCard(r3Identity);
  const saved = {...initialWired, last:"10.42.0.160"};
  // Each subtest owns a new browser and a cold boot of the same SD card.
  // The WAN port is absent and HTTPS is reachable only over loopback.
  async function dashboard(t, locale, expected) {
    const port = await loopbackPort();
    const router = await bootR3(t, dir, {port});
    const page = await admin(t, port, {identity:r3Identity, card, services:wiredServices, router, locale});
    assert.equal(await page.locator("#bundle, #update-review").count(), 0);
    // Same-origin POSTs must stop at the missing-slot guard before any operation starts.
    for (const [path, type, body] of [
      ["/api/v1/update", "application/octet-stream", "invalid"],
      ["/api/v1/update/confirm", "application/json", "{}"],
    ]) {
      const [status, operation] = await page.evaluate(async ([path, type, body]) => {
        const reply = await fetch(path, {method:"POST", headers:{"Content-Type":type}, body});
        return [reply.status, reply.headers.get("x-openlepus-operation")];
      }, [path, type, body]);
      assert.equal(status, 405, path);
      assert.equal(operation, null, path);
    }
    const {feed, data} = await subscriptionOnReload(page);
    const network = data["network.status"];
    assert.equal(network.controller, "Current");
    assert.equal(network.deadline, 0);
    assert.equal(network.storage.wired, "ready");
    assert.deepEqual(network.settings, expected);
    assert.equal(network.dhcp.storage, "Ready");
    assert.equal(network.dhcp.pool.bound, 1);
    assert.equal(network.leases.length, 1);
    const [lease] = network.leases;
    assert.equal(lease.name, hostname);
    assert.equal(lease.address, address.join("."));
    assert.equal(lease.mac, peer.mac.toString("hex").match(/../g).join(":"));
    assert(BigInt(lease.expires) > BigInt(network.evidence.wired_dhcp_epoch));
    // Readiness may have advanced between the snapshot and page load.
    // The current localized indicator observes both snapshots and updates.
    const label = locale === "zh-CN" ? "本地服务就绪" : "Local service ready";
    await page.locator("#dns-wired-local").filter({hasText:label}).waitFor();
    await page.locator("#lease-count").filter({hasText:/^1$/}).waitFor();
    for (const value of [lease.name, lease.address, lease.mac]) {
      await page.locator("#leases").filter({hasText:value}).waitFor();
    }
    // Opening the history view replaces the selection before the trial.
    // Capture that stream so only the later HTTPS restart counts as recovery.
    const [editor] = await Promise.all([
      page.waitForEvent("observation"), page.locator("#wired-toggle").click(),
    ]);
    await page.locator("#apply:enabled").waitFor();
    assert(feed.closed && !editor.closed);
    assert.equal(await page.locator("#set-last").inputValue(), expected.last);
    return {page, feed:editor};
  }

  await t.test("offline HTTPS shows the lease, reconnects for trial and pushes confirmation", async t => {
    const {page, feed} = await dashboard(t, "zh-CN", initialWired);
    // Activation restarts the HTTPS proxy. The existing document must
    // reconnect on its own and get a fresh snapshot before confirmation.
    let subscription, trial;
    page.on("observation", next => next.on("frame", ({payload}) => {
      const {type, data} = JSON.parse(payload);
      if (type === "snapshot") subscription = next;
      const net = data?.["network.status"];
      if (next === subscription && net?.deadline > 0) trial = net;
    }));
    await page.locator("#set-last").fill(saved.last);
    await page.locator("#apply:enabled").click();
    await page.locator("#confirm:enabled").waitFor();
    assert(feed.closed && subscription && !subscription.closed);
    assert(trial?.trial_id);
    assert.deepEqual(trial.settings, saved);
    const [committed] = await Promise.all([
      pushed(subscription, n => n.deadline === 0 && n.settings.last === saved.last &&
        n.storage.wired === "ready" && !n.wired_request),
      page.locator("#confirm:enabled").click(),
    ]);
    assert.equal(committed.trial_id, undefined);
    assert.deepEqual(committed.settings, saved);
    await page.locator("#apply:enabled").waitFor();
  });
  await t.test("a new HTTPS snapshot reads the confirmed pool after cold boot", async t => {
    await dashboard(t, "en-GB", saved);
  });
});
