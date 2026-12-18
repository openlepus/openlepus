import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { setTimeout as delay } from "node:timers/promises";
import { buildPath } from "../e2e/artifacts.mjs";

const packaging = ["separate", "family", "single"];
export const layouts = [...packaging, ...packaging.map(name => name + "-init")];
// Keep protocol and measurement keys independent of executable names.
export const daemons = {dhcp:"dhcpd", dns:"dnsd", https:"httpd", ntp:"ntpd"};
export const providers = {
  dhcp:{archive:"providers", workers:["dhcp"]},
  dns:{archive:"providers-dns", workers:["dns"]},
  native:{archive:"providers-native", workers:["dhcp","dns"]},
};

export function manifest(layout) {
  assert(layouts.includes(layout), "unknown service layout");
  const result = JSON.parse(readFileSync(buildPath("layouts", layout, "manifest.json")));
  assert.equal(result.layout, layout);
  return result;
}

function fields(line) {
  return Object.fromEntries([...line.matchAll(/(\w+)=([^ ]+)/g)].map(([, name, value]) =>
    [name, /^\d+$/.test(value) ? Number(value) : value]));
}

const roles = ["init","network","manager","dhcp","dns","https"];

export async function snapshot(router, plan, disabled = false) {
  assert.equal(plan.roles.https.path, plan.roles.manager.path);
  assert.equal(plan.roles.https.parent, "network");
  assert.equal(plan.roles.https.fixture, false);
  const provider = plan.services !== undefined;
  let expected = disabled ? roles.filter(name => name !== "dhcp") : roles;
  if (provider) {
    assert(Object.hasOwn(providers, plan.services));
    assert.equal(plan.layout, "single");
    assert(!disabled);
    const {workers} = providers[plan.services];
    expected = ["init","network","manager","https","ntp",...workers];
    assert.deepEqual(Object.keys(plan.roles).sort(), [...expected].sort());
    for (const worker of workers) {
      assert.equal(plan.roles[worker].fixture, false);
      assert.equal(plan.roles[worker].parent, "network");
    }
  }
  const end = performance.now() + 18000;
  while (performance.now() < end) {
    const children = {};
    router.send(disabled ? "snapshot-disabled" : "snapshot");
    for (;;) {
      const [line] = await router.expect(/^MC1 (?:role=|snapshot |retry|error).*/, 5000);
      if (line.startsWith("MC1 retry")) break;
      assert(!line.startsWith("MC1 error"), line);
      const row = fields(line);
      if (line.startsWith("MC1 role=")) {
        assert(expected.includes(row.role) && !children[row.role], line);
        children[row.role] = row;
        continue;
      }
      assert.equal(row.layout, plan.layout);
      assert.equal(Object.keys(children).length, expected.length);
      assert.equal(new Set(Object.values(children).map(r => r.pid)).size, expected.length);
      assert.equal(children.init.pid, 1);
      if (plan.services === "native") {
        assert.equal(row.dnsmasq, 0);
        assert.equal(row.provider, 0);
      } else {
        assert(row.dnsmasq > 1 && Object.values(children).every(r => r.pid !== row.dnsmasq));
        assert(row.provider > 0, "missing dnsmasq PSS");
      }
      let total = 0;
      for (const name of expected) {
        const current = children[name];
        const spec = plan.roles[name];
        assert.equal(current.exe, spec.path);
        assert.equal(current.ppid, spec.parent ? children[spec.parent].pid : 0);
        const uid = name === "https" ? 65534 : spec.fixture ? {dhcp:65532, dns:65533}[name] : 0;
        assert.equal(current.uid, uid);
        assert.equal(current.gid, uid);
        assert.equal(current.nnp, name === "init" ? 0 : 1);
        assert(current.inode > 0, name + " inode=" + current.inode);
        assert(current.pss > 0, name + " PSS=" + current.pss);
        total += current.pss;
        for (const other of expected) {
          const shared = spec.path === plan.roles[other].path;
          assert.equal(current.inode === children[other].inode, shared);
        }
      }
      assert.equal(row.total, total);
      return {children, ...row};
    }
    await delay(150);
  }
  assert.fail("no complete process snapshot after retry");
}

export function sameRoles(before, after, replaced = []) {
  for (const name of Object.keys(after.children)) {
    const prior = before.children[name];
    const next = after.children[name];
    assert.equal(next.inode, prior.inode);
    assert.equal(next.pid === prior.pid && next.start === prior.start,
      !replaced.includes(name), "process identity for " + name);
  }
}

export async function interrupt(t, router, plan, before, role) {
  const cmd = role === "manager" ? "restart" : "kill-" + role;
  const start = performance.now();
  router.send(cmd);
  const pid = before.children[role].pid;
  await router.expect(new RegExp("^init: " + cmd + " pid=" + pid + "$"));
  await router.expect(new RegExp("^MC1 reaped role=" + role + " pid=" + pid + "$"));
  if (role === "manager") {
    // Sample the replacement after its own listener is ready. PID 1's
    // launch notification still ends the independent forwarding window.
    await router.expect(/^OpenLepus OS  http:\/\/127\.0\.0\.1:8787\/$/, 18000);
  }
  const after = await snapshot(router, plan);
  sameRoles(before, after, [role]);
  const elapsed = Math.round(performance.now() - start);
  t.diagnostic(role + " replacement " + elapsed + " ms " + JSON.stringify(after.children[role]));
  const fixtures = ["dhcp","dns"];
  for (const fixture of fixtures) {
    if (fixture !== role) {
      assert(after.children[fixture].progress > before.children[fixture].progress,
        fixture + " made no progress during replacement");
    }
  }
  // A guest tick can span several host polling intervals under emulation.
  const end = performance.now() + 5000;
  while (performance.now() < end) {
    await delay(350);
    const next = await snapshot(router, plan);
    sameRoles(after, next);
    if (fixtures.every(name => next.children[name].progress > after.children[name].progress)) return next;
  }
  assert.fail("fixture progress stalled after replacing " + role);
}
