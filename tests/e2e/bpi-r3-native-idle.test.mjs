import assert from "node:assert/strict";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {bootR3} from "./bpi-r3.mjs";
import {loopbackPort} from "./loopback.mjs";
import {expectWeb} from "./web-api.mjs";

// Run explicitly for qualification. Keep the production 15-minute deadline;
// no test-only timeout or guest clock change enters the image.
test("native UART expires an unattended session while Web remains reachable", {timeout:1080000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-idle-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const identity = "device-hardware-native-shell";
  const password = (await readFile(buildPath(identity, "serial-password"), "utf8")).trim();
  const port = await loopbackPort();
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
  // HTTPS samples do not write to the UART. Check for premature expiry or a
  // replacement login process independently of the expected timeout message.
  for (let minute = 1; minute <= 14; minute++) {
    await vm.rejectOutput(/Session timed out|init: serial rescue pid=\d+/, 60000);
    await expectWeb(port, identity);
    console.log("UART idle qualification: minute " + minute + ", Web responsive");
  }
  await vm.expect(/Session timed out/, 120000);
  const elapsed = performance.now() - started;
  assert(elapsed >= 895000, "session must retain the normal 15-minute idle window");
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
  t.diagnostic("Unattended UART session expired after " + Math.round(elapsed) + " ms; fresh authentication and Web access passed");
});
