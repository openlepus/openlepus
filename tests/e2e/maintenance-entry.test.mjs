import assert from "node:assert/strict";
import {spawnSync} from "node:child_process";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";

const executable = buildPath("llvm/debug/build/openlepus/network/providers/providers.exe");
const development = buildPath("llvm/debug/build/openlepus/network/providers_development/providers_development.exe");
const env = {...process.env};
delete env.OPENLEPUS_WAN_CLIENT_ID;
delete env.OPENLEPUS_WAN_INTERFACE;

for (const [profile, file] of [["maintenance", executable], ["development", development]]) {
  function run(argv0, args, vars = env) {
    const result = spawnSync(file, args, {argv0, env:vars, input:"", encoding:"utf8", timeout:5000});
    assert.ifError(result.error);
    return result;
  }

  test(profile + " dispatches direct commands and preserves invalid arguments", () => {
    const uptime = run("/bin/uptime", []);
    assert.equal(uptime.status, 0);
    assert.match(uptime.stdout, /Uptime: \d+ s/);
    for (const [path, arg] of [["/bin/uptime", "--bad"], ["/bin/cat", "/etc/shadow"],
        ["/bin/ip", "write"], ["/sbin/service", "start"], ["/bin/lsh", "--bad"], ["-lsh", "--bad"]]) {
      assert.equal(run(path, [arg]).status, 2, path);
    }
    if (profile === "development") assert.equal(run("/sbin/lepus", ["shell"]).status, 64);
  });

  test(profile + " rejects each retired WAN marker before diagnostics or login", () => {
    for (const marker of ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"]) {
      for (const value of ["", "partial"]) {
        for (const [path, args] of [["/bin/uptime", []], ["/bin/lsh", ["--bad"]], ["-lsh", ["--bad"]], ["lepus", ["shell"]]]) {
          const result = run(path, args, {...env, [marker]:value});
          assert.equal(result.status, 64, marker + " " + path);
          assert.doesNotMatch(result.stdout, /Uptime:|lepus> /);
        }
      }
    }
  });
}
