import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {bootR3, checkHardwareLayout} from "./bpi-r3.mjs";
import {loopbackPort} from "./loopback.mjs";
import {checkDeviceIdentity} from "./setup-card.mjs";
import {expectWeb} from "./web-api.mjs";

test("production UART stays log-only while authenticated API remains available", {timeout:180000}, async t => {
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "hardware");
  const dir = await mkdtemp("/tmp/openlepus-production-uart-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const identity = "device-hardware";
  const archive = await readFile(buildPath(identity, "boot.cpio"));
  checkHardwareLayout(archive);
  const entries = execFileSync("cpio", ["-it", "--quiet"], {input:archive, encoding:"utf8"}).split("\n");
  for (const path of ["bin/lsh", "bin/login", "etc/lepus-serial-credential", "etc/lepus-native-shell", "sbin/serial-rescue"]) {
    assert(!entries.includes(path), path);
  }
  checkDeviceIdentity(identity, archive);
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port, serialInput:true});
  router.send("OPENLEPUS_UART_INPUT_SENTINEL");
  router.send("root");
  router.send("\x03");
  const forbidden = /OPENLEPUS_UART_INPUT_SENTINEL|login: |Password: |lepus> |(?:^|\n)(?:\/|~) # /;
  await router.rejectOutput(forbidden, 3000).catch(error => {
    t.diagnostic("Unexpected UART marker: " + (router.pendingOutput().match(forbidden)?.[0] ?? "unknown"));
    throw error;
  });
  await expectWeb(port, identity);
});
