import {execFileSync, spawn} from "node:child_process";
import {once} from "node:events";
import {createInterface} from "node:readline";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";

for (const module of ["browser", "rescue-fixture"]) {
  execFileSync("moon", ["-C", "tests/e2e/" + module, "build", "--deny-warn"], {stdio:"inherit"});
}
const {rescueSubscription} = await import("./browser/_build/js/debug/build/browser.js");
const fixture = "tests/e2e/rescue-fixture/_build/native/debug/build/rescue-fixture.exe";
const assets = buildPath("wasm-gc/release/build/openlepus/dashboard");

// Keep Node test filters and deadlines. The fixture exits on stdin EOF.
for (const lang of ["en", "zh-CN"]) for (const stall of ["headers", "snapshot", "module"]) {
  const name = stall === "module" ? "Rescue retires a stalled transfer module "
    : "Rescue bounds the first snapshot after reconnect: " + stall + " ";
  test(name + lang, {timeout:20000}, async t => {
    const child = spawn(fixture, [assets, lang, stall], {stdio:["pipe", "pipe", "inherit"]});
    const closed = once(child, "close");
    t.after(async () => {
      child.stdin.end();
      const timer = setTimeout(() => child.kill("SIGKILL"), 2000);
      try {
        const [code, signal] = await closed;
        if (code !== 0) throw new Error("Rescue fixture exited with " + (signal ?? code));
      } finally { clearTimeout(timer); }
    });
    const lines = createInterface({input:child.stdout})[Symbol.asyncIterator]();
    async function exchange(command) {
      if (command) child.stdin.write(command + "\n");
      const {value, done} = await lines.next();
      if (done) throw new Error("Rescue fixture closed before replying");
      return value;
    }
    await rescueSubscription(await exchange(), lang, stall, exchange, s => t.diagnostic(s), t.signal);
  });
}
