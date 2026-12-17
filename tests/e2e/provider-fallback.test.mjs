import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import test from "node:test";
import { admin, boot, firmware, networkOnReload, wiredServices } from "./router-lab.mjs";
import { loopbackPort } from "./loopback.mjs";
import { dnsCommand } from "./controller.mjs";
import { ACK, DISCOVER, OFFER, RELEASE, REQUEST, client, openDhcp } from "./dhcp-client.mjs";
import { A, answer, query, rr, TXT } from "./dns-wire.mjs";
import { providers } from "../service-layouts/roles.mjs";

const nativeDhcp = profile => providers[profile]?.workers.includes("dhcp") ?? false;
const firstIp = "10.42.0.198", reservedIp = "10.42.0.199";
const ip = address => Buffer.from(address.split(".").map(Number));
const first = ip(firstIp), last = ip(reservedIp), server = ip("10.42.0.1");
const rival = client(240);

// This test controls every client on an isolated link. It does not infer
// safety on a real LAN from an empty lease table or the absence of a reply.
function canBoot(profile, outstanding) {
  if (outstanding && !(nativeDhcp(outstanding.profile) && nativeDhcp(profile))) {
    throw new Error("drain the previous DHCP authority before reboot");
  }
}

async function owners(device, profile) {
  device.send("owner-status");
  await device.expect(/^init: owner-status$/);
  await device.expect(/^owner: lan-dns=1 radio-dns=0 proxy=1 ap=0 station=0$/);
  await device.expect(/^owner: lan-dhcp=1 radio-dhcp=0$/);
  const dns = await dnsCommand(device, "dns-status");
  const dhcp = await dnsCommand(device, "dhcp-status");
  assert(Number(dns.lan) > 1 && Number(dhcp.lan) > 1);
  assert.equal(dns.lan === dhcp.lan, profile === "combined");
}

async function post(page, path, body) {
  const code = await page.evaluate(async ({path, body}) => {
    const response = await fetch("/api/v1/" + path, {method:"POST",
      headers:{"Content-Type":"application/json"}, body:JSON.stringify(body),
      signal:AbortSignal.timeout(10000)});
    return response.status;
  }, {path, body});
  assert.equal(code, 202, path);
}

async function confirmed(page, profile = "native") {
  const net = await networkOnReload(page);
  assert.equal(net.controller, "Current");
  assert.equal(net.storage.wired, "ready");
  assert.equal(net.deadline, 0);
  assert.equal(net.wired_request, undefined);
  assert.equal(net.trial_id, undefined);
  assert.deepEqual(net.leases, []);
  if (nativeDhcp(profile)) {
    assert.equal(net.dhcp?.storage, "Ready");
    assert.equal(net.dhcp.pool.bound, 0);
  } else assert.equal(net.dhcp, undefined);
  return net.settings;
}

async function trial(router, page, candidate, confirm = true) {
  await post(page, "config", candidate);
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").waitFor();
  const {settings, deadline, trial_id} = await networkOnReload(page);
  assert.deepEqual(settings, candidate);
  assert(deadline > 0 && trial_id);
  if (!confirm) return;
  await post(page, "confirm", {deadline, trial_id});
  await router.expect(/^settings committed$/);
  assert.deepEqual(await confirmed(page), candidate);
}

async function dns(link, client, address, profile) {
  for (const [request, type, expected] of [
    [query("ready.openlepus.test", TXT), TXT, Buffer.from("\x05wired")],
    [query("origin.test"), A, ip("192.0.2.1")],
  ]) {
    const reply = await link.dns(client, address, request);
    assert.deepEqual(reply.subarray(0, 2), request.subarray(0, 2));
    assert.deepEqual(reply.subarray(12, request.length), request.subarray(12));
    assert.equal(reply[2] & 0x82, 0x80);
    assert.equal(reply[3] & 15, 0);
    assert.equal(reply.readUInt16BE(6), 1);
    assert.deepEqual(reply.subarray(-expected.length), expected);
    if (type === A && providers[profile]?.workers.includes("dns")) {
      assert.deepEqual(reply, answer(request, {aa:true, record:rr(A, expected, 0)}));
    }
  }
}

test("cold transitions with confirmed settings and one controlled dynamic slot", {timeout:300000}, async t => {
  assert(!firmware && !process.env.LAB_TRACE);
  const dir = await mkdtemp("/tmp/openlepus-provider-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const backup = dir + "/confirmed.json";
  const restore = async () => JSON.parse(await readFile(backup, "utf8"));
  let disk = false, outstanding;
  async function stage(name, profile, manage, run) {
    canBoot(profile, outstanding);
    let finished = false;
    await t.test(profile + " " + name, async step => {
      for (const socket of ["lan", "wan"]) await rm(dir + "/" + socket, {force:true});
      let starts = 0;
      const port = manage ? await loopbackPort() : undefined;
      const wired = manage ? {wan:"eth1", lan:"eth0"} : undefined;
      const device = boot(step, dir, "router", [["wan","01:01"],["lan","02:01"]], port,
        {profile, wired, radios:0, reuseState:disk, onLine:line => {
          if (line === "startup owner") starts++;
        }});
      await device.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  http:\/\/127.0.0.1:8787\/$/]);
      disk = true;
      if (manage) {
        const page = await admin(step, port, {identity:"wired", services:wiredServices, trace:device.trace});
        await run(device, page);
      } else {
        await run(device, step);
        await owners(device, profile);
      }
      assert.equal(starts, 1);
      finished = true;
    });
    assert(finished, "stop after failed phase");
  }

  // Only management phases use the standard restricted 127.0.0.1
  // forward. The isolated client sessions below have no host network.
  await stage("confirm a non-default pool and a reservation", "native", true, async (device, page) => {
    const candidate = {...await confirmed(page), first:firstIp, last:reservedIp,
      reservations:[{mac:"52:54:00:00:02:02", address:reservedIp}]};
    await trial(device, page, candidate);
    await writeFile(backup, JSON.stringify(await confirmed(page)), {mode:0o600});
    await trial(device, page, {...candidate, first:"10.42.0.197"}, false);
  });
  await stage("reboot on the original provider and reject the unconfirmed candidate", "native", true,
    async (_, page) => assert.deepEqual(await confirmed(page), await restore()));

  let identity = 1;
  async function exercise(profile, keep = false) {
    const returning = !!outstanding;
    const peer = outstanding?.peer ?? client(identity++, 255);
    await stage((returning ? "INIT-REBOOT" : "DORA") + (keep ? ", retain" : ", drain"),
      profile, false, async (device, step) => {
        const link = await openDhcp(step, dir + "/lan", {mac:Buffer.from("525400000201", "hex"),
          server, first, last, mask:ip("255.255.255.0"), router:server, dns:server,
          leaseSeconds:3600, durable:true, reference:!nativeDhcp(profile)});
        if (returning) {
          link.send(rival, DISCOVER, {requested:first, flag:true});
          await link.quiet();
          const request = link.send(peer, REQUEST, {requested:first, flag:true});
          assert.deepEqual(await link.reply(request, ACK, outstanding.request), first);
          await link.resolve(peer, first);
        } else {
          const {address, request} = await link.bind(peer, {requested:last});
          assert.deepEqual(address, first, "must not allocate the reservation to another MAC");
          outstanding = {profile, peer, request};
        }
        await dns(link, peer, first, profile);
        assert.throws(() => canBoot(nativeDhcp(profile) ? "combined" : "native", outstanding), /drain/);
        if (!nativeDhcp(profile)) {
          assert.throws(() => canBoot(profile === "dns" ? "combined" : "dns", outstanding), /drain/);
        }
        if (!keep) {
          link.send(peer, RELEASE, {ciaddr:first, selected:server, unicast:true});
          link.forget(first);
          // RELEASE has no ACK. Require an OFFER to a different identity
          // for the exact address. Do not select the offer or grant a lease.
          const other = link.send(rival, DISCOVER, {requested:first, flag:true});
          assert.deepEqual(await link.reply(other, OFFER), first);
          outstanding = undefined;
        }
      });
  }

  // The same durable DHCP authority can preserve its still-valid lease
  // across a DNS-only round trip. The reference DHCP table is volatile.
  await exercise("dhcp", true);
  await exercise("native", true);
  await exercise("dhcp");
  await exercise("combined");
  await stage("read saved reservations on the fallback provider", "combined", true,
    async (_, page) => assert.deepEqual(await confirmed(page, "combined"), await restore()));
  await exercise("split");
  await exercise("dns");
  await exercise("native");
  await exercise("dns");
  await exercise("combined");
  await exercise("dhcp");
  assert.equal(outstanding, undefined);

  await stage("read back settings and reapply a backup through confirmation", "native", true,
    async (device, page) => {
      const saved = await restore();
      assert.deepEqual(await confirmed(page), saved);
      await trial(device, page, {...saved, allow_http:!saved.allow_http});
      await trial(device, page, saved);
    });
  // The final isolated peer and disk are discarded together. No further
  // provider starts while that client holds its reserved address.
  await stage("reserved guest lease and independent TCP DNS", "native", false, async (device, step) => {
    const guest = boot(step, dir, "lease", [["lan","02:02"]], undefined, {dnsProbe:true});
    await guest.expect(/^lease=10\.42\.0\.199 mask=255\.255\.255\.0 gateway=10\.42\.0\.1 dns=10\.42\.0\.1$/);
    await guest.expect(/^dns tcp wired ready$/);
  });
});
