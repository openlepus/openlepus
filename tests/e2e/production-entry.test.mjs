import assert from "node:assert/strict";
import {execFileSync, spawnSync} from "node:child_process";
import {linkSync, mkdtempSync, rmSync} from "node:fs";
import {dirname, join} from "node:path";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";

const executable = buildPath("llvm/debug/build/openlepus/network/providers_production/providers_production.exe");
const env = {...process.env};
delete env.OPENLEPUS_WAN_CLIENT_ID;
delete env.OPENLEPUS_WAN_INTERFACE;

test("production binary rejects maintenance entry names even when argv zero is forged", () => {
  for (const [argv0, args] of [["/bin/lsh", []], ["-lsh", []], ["/sbin/lepus", ["shell"]]]) {
    const result = spawnSync(executable, args, {argv0, env, input:"", encoding:"utf8", timeout:5000});
    assert.ifError(result.error);
    assert.equal(result.status, 64, argv0);
    assert.doesNotMatch(result.stdout, /lepus> /);
  }
});

test("service names alone do not grant a role", () => {
  for (const role of ["network", "manager", "httpd", "dhcpd", "dnsd", "ntpd"]) {
    const result = spawnSync(executable, [], {argv0:"/sbin/" + role, env, input:"", encoding:"utf8", timeout:5000});
    assert.ifError(result.error);
    assert.equal(result.status, 64, role);
  }
  for (const name of ["lab", "family", "single", "fixture", "unknown"]) {
    const result = spawnSync(executable, [], {argv0:"/sbin/" + name, env, input:"", encoding:"utf8", timeout:5000});
    assert.ifError(result.error);
    assert.equal(result.status, 64, name);
  }
});

test("retired WAN callbacks cannot select a service in production", () => {
  const markers = {
    OPENLEPUS_WAN_CLIENT_ID:"01525400000101", OPENLEPUS_WAN_INTERFACE:"eth1",
    OPENLEPUS_WAN:"eth1", OPENLEPUS_LAN:"eth0", OPENLEPUS_ROLE:"router",
    OPENLEPUS_SERVICES:"native", interface:"eth1",
  };
  for (const [argv0, args] of [["/sbin/network", ["bound"]], ["/sbin/lepus", ["renew"]], ["/sbin/dhcpd", []]]) {
    const result = spawnSync(executable, args, {argv0, env:{...env, ...markers}, encoding:"utf8", timeout:5000});
    assert.ifError(result.error);
    assert.equal(result.status, 64, argv0);
    assert.doesNotMatch(result.stdout, /openlepus-wan|routing ready/);
  }
});

test("production rejects undeclared links and prefixed diagnostics", t => {
  const dir = mkdtempSync(join(dirname(executable), "entry-"));
  t.after(() => rmSync(dir, {recursive:true, force:true}));
  for (const name of ["help", "version", "uptime", "status", "lsh", "unknown"]) {
    const path = join(dir, name);
    linkSync(executable, path);
    for (const [file, argv0, args] of [[path, path, []], [executable, "/sbin/lepus", [name]],
      [executable, "lepus", [name]], [executable, "unknown", [name]]]) {
      const result = spawnSync(file, args, {argv0, env, input:"", encoding:"utf8", timeout:5000});
      assert.ifError(result.error);
      assert.equal(result.status, 64, [argv0, ...args].join(" "));
      assert.equal(result.stdout, "");
    }
  }
});

test("only explicit diagnostic profiles accept legacy prefixes", () => {
  for (const profile of ["providers_serial", "providers", "providers_development"]) {
    const file = buildPath(`llvm/debug/build/openlepus/network/${profile}/${profile}.exe`);
    function run(argv0, args, vars = env) {
      const result = spawnSync(file, args, {argv0, env:vars, input:"", encoding:"utf8", timeout:5000});
      assert.ifError(result.error);
      return result;
    }
    for (const name of ["uptime", "help", "version"]) {
      assert.equal(run("/sbin/lepus", [name]).status, 0, profile);
      assert.equal(run("/bin/" + name, []).status, profile === "providers_serial" ? 64 : 0, profile);
      assert.equal(run("unknown", [name]).status, 64, profile);
      assert.equal(run("lepus", [name, "extra"]).status, 64, profile);
      for (const marker of ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"]) {
        assert.equal(run("lepus", [name], {...env, [marker]:"partial"}).status, 64, profile);
      }
    }
    if (profile === "providers_serial") assert.equal(run("/bin/lsh", []).status, 64);
  }
});

test("each entry links only its own service and shell catalogs", () => {
  const tree = JSON.parse(execFileSync("moon", ["-C", "apps/network", "tree", "--package", "--target", "llvm", "--json"], {encoding:"utf8"}));
  assert.equal(tree.status, "success");
  for (const [entry, catalog, shell] of [
    ["providers_production", "production", null],
    ["providers_serial", "production", null],
    ["providers", "maintenance", "commands"],
    ["providers_development", "development", "commands_development"],
  ]) {
    const start = tree.nodes.findIndex(n => n.module === "openlepus/network" && n.rel === entry);
    assert(start >= 0, entry);
    const seen = new Set([start]);
    for (const from of seen) {
      for (const edge of tree.edges) {
        if (edge.from === from && edge.kinds.includes("source")) seen.add(edge.to);
      }
    }
    const paths = new Set(Array.from(seen, i => tree.nodes[i].module + "/" + tree.nodes[i].rel));
    for (const name of ["production", "maintenance", "development"]) {
      assert.equal(paths.has("openlepus/network/command_catalog/" + name), catalog === name, entry + " " + name);
    }
    for (const name of ["commands", "commands_development"]) {
      assert.equal(paths.has("openlepus/services/shell/" + name), shell === name, entry + " " + name);
    }
    assert.equal(paths.has("openlepus/services/shell"), shell !== null, entry);
    assert.equal(paths.has("openlepus/services/diagnostics"), entry !== "providers_production", entry);
  }
});
