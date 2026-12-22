import assert from "node:assert/strict";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {bootR3, checkTfWeb} from "./bpi-r3.mjs";
import { checkHardwareLayout } from "./device-archive.mjs";
import {loopbackPort} from "./loopback.mjs";
import {checkDeviceIdentity} from "./setup-card.mjs";
import {expectWeb} from "./web-api.mjs";

test("production UART stays log-only while HTTPS remains available", {timeout:180000}, async t => {
  const local = process.env.OPENLEPUS_BPI_R3_TARGET === "tf-local";
  if (!local) assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "hardware");
  const dir = await mkdtemp("/tmp/openlepus-production-uart-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const identity = local ? "device-tf-local" : "device-hardware";
  const archive = await readFile(buildPath(identity, "boot.cpio"));
  const entries = checkHardwareLayout(archive);
  for (const path of ["bin/lsh", "bin/login", "etc/lepus-serial-credential", "etc/lepus-native-shell", "sbin/serial-rescue"]) {
    assert(!entries.includes(path), path);
  }
  if (!local) checkDeviceIdentity(identity, archive);
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port, serialInput:true});
  router.send("OPENLEPUS_UART_INPUT_SENTINEL");
  router.send("root");
  router.send("\x03");
  const forbidden = /OPENLEPUS_UART_INPUT_SENTINEL|Press Enter to open the demo shell|login: |Password: |lepus> |(?:^|\n)(?:\/|~) # /;
  await router.rejectOutput(forbidden, 3000).catch(error => {
    t.diagnostic("Unexpected UART marker: " + (router.pendingOutput().match(forbidden)?.[0] ?? "unknown"));
    throw error;
  });
  if (local) await checkTfWeb(port, router.identity);
  else await expectWeb(port, identity);
});
