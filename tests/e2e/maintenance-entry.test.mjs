import assert from "node:assert/strict";
import {execFileSync, spawnSync} from "node:child_process";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";

const executable = buildPath("llvm/debug/build/openlepus/network/providers/providers.exe");
const development = buildPath("llvm/debug/build/openlepus/network/providers_development/providers_development.exe");
const env = {...process.env};
delete env.OPENLEPUS_WAN_CLIENT_ID;
delete env.OPENLEPUS_WAN_INTERFACE;

function run(argv0, args, vars = env) {
  const result = spawnSync(executable, args, {argv0, env:vars, input:"", encoding:"utf8", timeout:5000});
  assert.ifError(result.error);
  return result;
}

test("maintenance diagnostics use their argv zero name and validate arguments", () => {
  const uptime = run("/bin/uptime", []);
  assert.equal(uptime.status, 0);
  assert.match(uptime.stdout, /Uptime: \d+ s/);
  assert.equal(run("/bin/uptime", ["--bad"]).status, 2);
  assert.equal(run("/bin/cat", ["/etc/shadow"]).status, 2);
  assert.equal(run("/bin/ip", ["write"]).status, 2);
  assert.equal(run("/sbin/service", ["start"]).status, 2);
});

test("development and maintenance binaries link only their own shell catalog", () => {
  const tree = JSON.parse(execFileSync("moon", ["-C", "apps/network", "tree", "--package", "--target", "llvm", "--json"], {encoding:"utf8"}));
  assert.equal(tree.status, "success");
  for (const [entry, expected, forbidden] of [
    ["providers", "shell/commands", "shell/commands_development"],
    ["providers_development", "shell/commands_development", "shell/commands"],
  ]) {
    const start = tree.nodes.findIndex(n => n.module === "openlepus/network" && n.rel === entry);
    assert(start >= 0, entry);
    const seen = new Set([start]), queue = [start];
    for (const from of queue) for (const edge of tree.edges) {
      if (edge.from === from && edge.kinds.includes("source") && !seen.has(edge.to)) {
        seen.add(edge.to);
        queue.push(edge.to);
      }
    }
    const paths = [...seen].map(i => tree.nodes[i]).filter(n => n.module === "openlepus/services").map(n => n.rel);
    assert(paths.includes(expected), `${entry} lacks ${expected}`);
    assert(!paths.includes(forbidden), `${entry} links ${forbidden}`);
  }
});

test("development diagnostics use their argv zero and reject partial WAN markers", () => {
  const ok = spawnSync(development, [], {argv0:"/bin/uptime", env, encoding:"utf8", timeout:5000});
  assert.ifError(ok.error);
  assert.equal(ok.status, 0);
  assert.match(ok.stdout, /Uptime: \d+ s/);
  for (const marker of ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"]) {
    const result = spawnSync(development, [], {argv0:"/bin/uptime", env:{...env, [marker]:"partial"}, encoding:"utf8", timeout:5000});
    assert.ifError(result.error);
    assert.equal(result.status, 64, marker);
  }
});

test("partial WAN callback markers cannot enter diagnostics", () => {
  for (const marker of ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"]) {
    const result = run("/bin/uptime", [], {...env, [marker]:"partial"});
    assert.equal(result.status, 64, marker);
    assert.doesNotMatch(result.stdout, /Uptime:/);
  }
});
