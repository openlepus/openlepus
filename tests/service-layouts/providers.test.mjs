import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname } from "node:path";
import test from "node:test";
import { buildPath } from "../e2e/artifacts.mjs";
import { manifest, sha } from "../e2e/public-archive.mjs";
import { boot, servicesProfile } from "../e2e/router-lab.mjs";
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
  assert(!entries.some(entry => ["network","router","usr/sbin/lepus-dhcp","usr/sbin/lepus-dns"].includes(entry.path)));
  for (const role of ["manager", "network", ...workers]) {
    assert.equal(plan.roles[role].path, "/sbin/lepus");
    assert.equal(plan.roles[role].sha256, service[0].sha256);
  }
  const device = await serviceClient(t, 255, archive);
  const sample = await snapshot(device, plan);
  const next = await snapshot(device, plan);
  sameRoles(sample, next);
  assert.equal(next.dnsmasq, sample.dnsmasq);
  const pids = Object.values(sample.children).map(r => r.role + "=" + r.pid);
  t.diagnostic("service PIDs " + pids.join(" ") + " dnsmasq=" + sample.dnsmasq);
});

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
    t.diagnostic(lease + " TCP wired ready from /sbin/lepus dns pid=" + after.children.dns.pid);
  });
}
