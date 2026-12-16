import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { buildPath } from "../e2e/artifacts.mjs";
import { manifest, sha } from "../e2e/public-archive.mjs";
import { serviceClient } from "../e2e/service-client.mjs";
import { snapshot } from "./roles.mjs";

test("wired multi-call DHCP serves a real client with independent DNS", {timeout:60000}, async t => {
  const plan = JSON.parse(readFileSync(buildPath("layouts", "providers", "manifest.json")));
  assert.equal(plan.layout, "single");
  assert.deepEqual(Object.keys(plan.roles).sort(), ["dhcp", "init", "manager", "network"]);
  assert.equal(plan.roles.dhcp.fixture, false);
  assert.equal(plan.roles.dhcp.parent, "network");
  const root = readFileSync(buildPath("layouts", "providers", "root.cpio"));
  assert.equal(sha(root), plan.root);
  const entries = manifest(root);
  const service = entries.filter(entry => entry.path.startsWith("sbin/lepus"));
  assert.equal(service.length, 1);
  assert.equal(service[0].path, "sbin/lepus");
  assert.equal(service[0].sha256, plan.roles.network.sha256);
  assert(!entries.some(entry => ["network", "router", "usr/sbin/lepus-dhcp"].includes(entry.path)));
  for (const role of ["manager", "network", "dhcp"]) {
    assert.equal(plan.roles[role].path, "/sbin/lepus");
    assert.equal(plan.roles[role].sha256, plan.roles.network.sha256);
  }
  const device = await serviceClient(t, 255, "providers");
  const {children} = await snapshot(device, plan);
  t.diagnostic("one service ELF, network PID " + children.network.pid +
    ", manager PID " + children.manager.pid + ", DHCP PID " + children.dhcp.pid);
});
