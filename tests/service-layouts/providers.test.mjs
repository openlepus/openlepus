import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { mkdtemp, rm } from "node:fs/promises";
import { dirname } from "node:path";
import test from "node:test";
import { buildPath } from "../e2e/artifacts.mjs";
import { ACK, client, openDhcp, REQUEST } from "../e2e/dhcp-client.mjs";
import { query, TXT } from "../e2e/dns-wire.mjs";
import { loopbackPort } from "../e2e/loopback.mjs";
import { manifest, sha } from "../e2e/public-archive.mjs";
import { admin, boot, servicesProfile } from "../e2e/router-lab.mjs";
import { serviceClient, serviceLan } from "../e2e/service-client.mjs";
import { providers, sameRoles, snapshot } from "./roles.mjs";

function providerPlan() {
  assert(Object.hasOwn(providers, servicesProfile), "select dhcp, dns or native");
  const {archive, workers} = providers[servicesProfile];
  const plan = JSON.parse(readFileSync(buildPath("layouts", archive, "manifest.json")));
  assert.equal(plan.layout, "single");
  assert.equal(plan.services, servicesProfile);
  return {archive, workers, plan};
}

test("wired multi-call services serve a leased client with " + servicesProfile, {timeout:60000}, async t => {
  const {archive, workers, plan} = providerPlan();
  const root = readFileSync(buildPath("layouts", archive, "root.cpio"));
  assert.equal(sha(root), plan.root);
  const entries = manifest(root);
  assert.equal(entries.find(e => e.path === "etc/lepus-layout").sha256, sha("single\n"));
  assert.equal(entries.find(e => e.path === "init").sha256, plan.roles.init.sha256);
  const service = entries.filter(entry => entry.path.startsWith("sbin/lepus"));
  assert.equal(service.length, 1);
  assert.equal(service[0].path, "sbin/lepus");
  assert.equal(service[0].sha256, sha(readFileSync(buildPath("aarch64/layouts/providers"))));
  assert.notEqual(service[0].sha256, plan.roles.init.sha256);
  assert(!entries.some(entry => ["network","router"].includes(entry.path) || entry.path.startsWith("usr/sbin/lepus-")));
  for (const role of ["manager", "network", "https", "ntp", ...workers]) {
    assert.equal(plan.roles[role].path, "/sbin/lepus");
    assert.equal(plan.roles[role].sha256, service[0].sha256);
  }
  assert.deepEqual(plan.roles.https.argv, ["/sbin/lepus", "httpd", "10.42.0.1"]);
  assert.deepEqual(plan.roles.ntp.argv, ["/sbin/lepus", "ntpd", "--pid-file=/run/ntp.pid", "10.42.0.1", "-"]);
  for (const worker of workers) {
    assert.deepEqual(plan.roles[worker].argv.slice(0, 3),
      ["/sbin/lepus", worker + "d", "--pid-file=/run/" + worker + ".pid"]);
  }
  const device = await serviceClient(t, 255, archive);
  const sample = await snapshot(device, plan);
  const next = await snapshot(device, plan);
  sameRoles(sample, next);
  assert.equal(next.dnsmasq, sample.dnsmasq);
  const pids = Object.values(sample.children).map(r => r.role + "=" + r.pid);
  t.diagnostic("service PIDs " + pids.join(" ") + " dnsmasq=" + sample.dnsmasq);
});

test("wired multi-call workers recover independently with " + servicesProfile, {timeout:90000}, async t => {
  const {archive, workers, plan} = providerPlan();
  const {path, scope, device} = await serviceLan(t, false, archive);
  const link = await openDhcp(t, path, scope);
  const peer = client(10, 255);
  const {address} = await link.bind(peer);
  async function renew() {
    const request = link.send(peer, REQUEST, {ciaddr:address, unicast:true});
    assert.deepEqual(await link.reply(request, ACK), address);
  }
  async function dns() {
    const request = query("ready.openlepus.test", TXT);
    const reply = await link.dns(peer, address, request);
    assert.deepEqual(reply.subarray(0,2), request.subarray(0,2));
    assert.deepEqual(reply.subarray(12,request.length), request.subarray(12));
    assert.equal(reply[2] & 0x82, 0x80);
    assert.equal(reply[3] & 15, 0);
    assert.equal(reply.readUInt16BE(6), 1);
    assert.deepEqual(reply.subarray(-6), Buffer.from("\x05wired"));
  }
  await dns();
  let before = await snapshot(device, plan);
  for (const role of [...workers, "ntp"]) {
    const pid = before.children[role].pid;
    device.send("kill-" + role);
    await device.expect(new RegExp("^init: kill-" + role + " pid=" + pid + "$"), 10000);
    await device.expect(new RegExp("^MC1 reaped role=" + role + " pid=" + pid + "$"), 10000);
    // Exercise the survivor immediately, before waiting for a full census.
    if (role === "dhcp") await dns();
    else await renew();
    const after = await snapshot(device, plan);
    sameRoles(before, after, [role]);
    assert.notEqual(after.children[role].pid, pid);
    assert.equal(after.dnsmasq, before.dnsmasq);
    // A new PID alone cannot establish lease recovery or DNS readiness.
    await renew();
    await dns();
    const stable = await snapshot(device, plan);
    sameRoles(after, stable);
    assert.equal(stable.dnsmasq, after.dnsmasq);
    t.diagnostic(role + " reaped pid=" + pid + " replacement pid=" + stable.children[role].pid);
    before = stable;
  }
});

if (servicesProfile === "native") {
  test("httpd recovers on the shared executable without replacing the LAN workers", {timeout:60000}, async t => {
    // Only this guest has loopback forwarding. The lease tests use a socket-only LAN.
    const {archive, plan} = providerPlan();
    const dir = await mkdtemp("/tmp/openlepus-httpd-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    const port = await loopbackPort();
    const wired = {wan:"eth1", lan:"eth0", layout:archive};
    const device = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port, {wired});
    await device.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  http:\/\/127\.0\.0\.1:8787\/$/]);
    await admin(t, port, {identity:"wired", firstOnly:true});
    const before = await snapshot(device, plan);
    const pid = before.children.https.pid;
    device.send("kill-httpd");
    await device.expect(new RegExp("^init: kill-httpd pid=" + pid + "$"));
    await device.expect(new RegExp("^MC1 reaped role=https pid=" + pid + "$"));
    const after = await snapshot(device, plan);
    sameRoles(before, after, ["https"]);
    assert.notEqual(after.children.https.pid, pid);
    await admin(t, port, {identity:"wired", firstOnly:true});
    sameRoles(after, await snapshot(device, plan));
  });
}

if (providers[servicesProfile]?.workers.includes("dns")) {
  test("wired multi-call DNS over TCP from an ARM64 DHCP client with " + servicesProfile, {timeout:75000}, async t => {
    // Use a fresh isolated link so the guest owns the LAN endpoint for
    // both DHCP and the TCP query to the resolver from its lease.
    const {archive, plan} = providerPlan();
    const {path, device} = await serviceLan(t, false, archive);
    const before = await snapshot(device, plan);
    const peer = boot(t, dirname(path), "lease", [["lan","02:02"]], undefined, {dnsProbe:true});
    const [lease] = await peer.expect(/^lease=10\.42\.0\.1(?:[0-4]\d|50) mask=255\.255\.255\.0 gateway=10\.42\.0\.1 dns=10\.42\.0\.1$/);
    const [, state] = await peer.expect(/^dns tcp wired (ready|failed)$/);
    assert.equal(state, "ready");
    const after = await snapshot(device, plan);
    sameRoles(before, after);
    assert.equal(after.dnsmasq, before.dnsmasq);
    t.diagnostic(lease + " TCP wired ready from /sbin/lepus dnsd pid=" + after.children.dns.pid);
  });
}
