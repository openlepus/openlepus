import assert from "node:assert/strict";
import {spawnSync} from "node:child_process";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";

const executable = buildPath("llvm/debug/build/openlepus/network/providers/providers.exe");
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

test("partial WAN callback markers cannot enter diagnostics", () => {
  for (const marker of ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"]) {
    const result = run("/bin/uptime", [], {...env, [marker]:"partial"});
    assert.equal(result.status, 64, marker);
    assert.doesNotMatch(result.stdout, /Uptime:/);
  }
});
