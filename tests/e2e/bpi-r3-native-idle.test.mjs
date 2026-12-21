import assert from "node:assert/strict";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {get} from "node:https";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {bootR3} from "./bpi-r3.mjs";
import {loopbackPort} from "./loopback.mjs";
import {expectWeb} from "./web-api.mjs";
import {setupCard} from "./setup-card.mjs";

// Run explicitly for qualification. Keep the production 15-minute deadline;
// no test-only timeout or guest clock change enters the image.
test("native UART expires an unattended session while Web remains reachable", {timeout:1080000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-idle-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const identity = "device-hardware-native-shell";
  const password = (await readFile(buildPath(identity, "serial-password"), "utf8")).trim();
  const port = await loopbackPort();
  const card = setupCard(identity);
  const ca = await readFile(buildPath(identity, "server.crt"));
  async function uptime() {
    return new Promise((resolve, reject) => {
      const request = get({hostname:"127.0.0.1", port, ca, path:"/api/v1/system",
        auth:card.username + ":" + card.password, agent:false, signal:AbortSignal.timeout(3000)}, response => {
        let text = "";
        response.on("data", bytes => {
          text += bytes.toString("utf8");
          if (text.length > 4096) request.destroy(Error("system observation too large"));
        });
        response.on("error", reject);
        response.on("end", () => {
          try {
            assert.equal(response.statusCode, 200);
            const value = JSON.parse(text).uptime_seconds;
            assert.match(value, /^\d+$/);
            resolve(BigInt(value));
          } catch (error) { reject(error); }
        });
      });
      request.once("error", reject);
    });
  }
  const vm = await bootR3(t, dir, {port, serialRescue:true, nativeShell:true});
  async function prompt() {
    const wake = setInterval(() => vm.send(""), 500);
    try {
      vm.send("");
      await vm.expect(/login: /, 15000);
    } finally { clearInterval(wake); }
    vm.send("root");
    await vm.expect(/Password: /, 5000);
  }
  await prompt();
  vm.send(password);
  await vm.expect(/lepus> /, 10000);
  vm.send("status");
  await vm.expect([/Memory total: \d+ bytes/, /\r?\n\r\x1b\[Klepus> /], 10000);
  const started = performance.now();
  await expectWeb(port, identity);
  const initial = await uptime();
  // HTTPS samples do not write to the UART. Check for premature expiry or a
  // replacement login process independently of the expected timeout message.
  for (let minute = 1; minute <= 14; minute++) {
    await vm.rejectOutput(/Session timed out|init: serial rescue pid=\d+/, 60000);
    const sample = await uptime();
    console.log("UART idle qualification: sample " + minute + ", guest elapsed " + (sample - initial) +
      " s, host elapsed " + Math.round(performance.now() - started) + " ms, Web responsive");
  }
  await vm.expect(/Session timed out/, 120000);
  const elapsed = performance.now() - started;
  const guestElapsed = await uptime() - initial;
  t.diagnostic("Idle timeout observed: guest " + guestElapsed + " s, host " + Math.round(elapsed) + " ms");
  await vm.expect(/init: serial rescue pid=\d+/, 15000);
  await expectWeb(port, identity);
  await prompt();
  const rejected = (password[0] === "0" ? "1" : "0") + password.slice(1);
  vm.send(rejected);
  await vm.expect(/Login incorrect/, 10000);
  await vm.expect(/login: /, 10000);
  vm.send("root");
  await vm.expect(/Password: /, 5000);
  vm.send(password);
  await vm.expect(/lepus> /, 10000);
  await expectWeb(port, identity);
  vm.send("exit");
  await vm.expect(/init: serial rescue pid=\d+/, 15000);
  // /proc/uptime is the device clock, independent of host scheduling and the
  // async timeout implementation. Whole-second rounding permits one second.
  assert(guestElapsed >= 899n, "session must retain the normal device idle window; guest " + guestElapsed + " s");
  assert(elapsed >= 840000, "the long check must not substitute an accelerated idle window");
  t.diagnostic("Unattended UART session expired after " + Math.round(elapsed) + " host ms and " + guestElapsed +
    " guest seconds; fresh authentication and Web access passed");
});
