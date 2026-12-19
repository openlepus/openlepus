import assert from "node:assert/strict";
import { readFileSync as read } from "node:fs";
import test from "node:test";
import { buildPath } from "../e2e/artifacts.mjs";
import { manifest as archive, sha } from "../e2e/public-archive.mjs";
import { layouts, manifest } from "./roles.mjs";

test("the controls replace only the wired launch layout", () => {
  const wired = read(buildPath("wired/router.cpio"));
  const original = archive(wired);
  assert(!original.some(e => ["usr/sbin/nginx","etc/admin.conf"].includes(e.path)));
  for (const marker of ["/run/sm-action","disable-dhcp","stale-dhcp","enable-dhcp","change-dhcp"]) {
    assert(!wired.includes(marker) && !wired.includes(marker,"utf16le"), marker);
  }
  const common = original.filter(e => !["router","network","init","sbin/init"].includes(e.path));
  const identity = read(buildPath("wired/identity.cpio"));
  const kernel = sha(read(buildPath("kernel/out/arch/arm64/boot/Image")));
  const control = manifest("separate");
  for (const layout of layouts) {
    const [packaging, supervisor] = layout.split("-");
    const plan = manifest(layout);
    const matched = manifest(packaging);
    const file = name => read(buildPath("layouts", layout, name + ".cpio"));
    const root = file("root");
    const entries = archive(root);
    const paths = new Set(Object.values(plan.roles).map(r => r.path.slice(1)));
    assert.equal(paths.size, {separate:5, family:3, single:2}[packaging]);
    assert.deepEqual(Object.keys(plan.roles), ["init","network","manager","dhcp","dns","https"]);
    assert.equal(plan.roles.https.path, plan.roles.manager.path);
    assert.equal(new Set(entries.map(e => e.path)).size, entries.length);
    const existing = entries.filter(e => !paths.has(e.path) && e.path !== "etc/lepus-layout");
    assert.deepEqual(existing, common);
    const selector = entries.find(e => e.path === "etc/lepus-layout");
    assert.equal(selector.mode, "100444");
    assert.equal(selector.sha256, sha(layout + "\n"));
    for (const [role, spec] of Object.entries(plan.roles)) {
      const fixture = role === "dhcp" || role === "dns";
      assert.equal(spec.fixture, fixture);
      if (role === "https") {
        assert.equal(spec.parent, "network");
        assert.deepEqual(spec.argv, [plan.roles.manager.path,"httpd","10.42.0.1"]);
      } else {
        assert.equal(spec.parent, role === "init" ? null : fixture && !supervisor ? "network" : "init");
        const arg = fixture ? role + "d" : role;
        assert.deepEqual(spec.argv, role === "init" ? ["/init"] : [spec.path,arg]);
        if (fixture && packaging === "separate") assert.equal(spec.path, "/sbin/lepus-" + arg);
      }
      if (role !== "init" && packaging === "single") assert.equal(spec.path, "/sbin/lepus");
      assert.equal(spec.path, matched.roles[role].path);
      assert.equal(spec.sha256, matched.roles[role].sha256);
      const elf = entries.find(e => "/" + e.path === spec.path);
      assert.equal(elf.mode, "100755");
      assert.equal(elf.sha256, spec.sha256);
    }
    assert.equal(plan.roles.init.sha256, control.roles.init.sha256);
    if (packaging !== "single") assert.equal(plan.roles.manager.sha256, control.roles.manager.sha256);
    assert.equal(plan.kernel, kernel);
    assert.equal(plan.root, sha(root));
    assert.equal(plan.observer, sha(file("observer")));
    assert.equal(plan.observer, control.observer);
    for (const marker of ["OPENLEPUS_STATION","OPENLEPUS_UPLINK","OPENLEPUS_PROBE_PEER",
      "/run/peer-action","/run/owner-action","relay ready","MC1 duplicate","MC1 reaped","snapshot-disabled"]) {
      assert(!root.includes(marker) && !root.includes(marker,"utf16le"), marker);
    }
    assert(file("boot").equals(Buffer.concat([root, identity, file("observer")])));
  }
});
