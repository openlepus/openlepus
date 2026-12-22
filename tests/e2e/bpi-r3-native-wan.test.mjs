import assert from "node:assert/strict";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {setTimeout as delay} from "node:timers/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {bootR3, enterDemoShell} from "./bpi-r3.mjs";
import { checkHardwareLayout } from "./device-archive.mjs";
import {loopbackPort} from "./loopback.mjs";
import {checkDeviceIdentity} from "./setup-card.mjs";
import {expectWeb} from "./web-api.mjs";

test("native maintenance keeps WAN renewal, gateway probing and Web available", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-wan-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const identity = "device-hardware-native-shell";
  const archive = await readFile(buildPath(identity, "boot.cpio"));
  const entries = checkHardwareLayout(archive);
  checkDeviceIdentity(identity, archive);
  if (process.env.OPENLEPUS_EXPECT_NO_BUSYBOX === "1") {
    assert(!entries.includes("bin/busybox"), "device archive contains BusyBox");
  }
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port, serialRescue:true, nativeShell:true, wanDhcp:true, echoPeer:true});
  for (let i = 0; i < 900 && router.upstream.acks < 2; i++) await delay(50);
  assert(router.upstream.acks >= 2, "independent upstream must receive acquisition and renewal requests");
  assert(router.upstream.gatewayEchoes > 0, "controller gateway probe must reach the independent upstream");
  await expectWeb(port, identity);
  await enterDemoShell(router);
  // Cancel only once the independent peer has seen an in-flight probe.
  const requests = router.upstream.echoRequests;
  router.upstream.echoEnabled = false;
  router.send("ping 192.0.2.2");
  for (let i = 0; i < 200 && router.upstream.echoRequests === requests; i++) await delay(10);
  assert.equal(router.upstream.echoRequests, requests + 1);
  router.send("\x03");
  const [cancelled] = await router.expect(/^[\s\S]*?\^C\r?\n\r\x1b\[Klepus> /, 5000);
  assert.doesNotMatch(cancelled, /No reply from|Diagnostic unavailable/);
  router.upstream.echoEnabled = true;
  const before = router.upstream.echoes;
  router.send("ping 192.0.2.2");
  await router.expect(/Reply from 192\.0\.2\.2: \d+ ms/, 10000);
  await router.expect(/lepus> /, 5000);
  assert(router.upstream.echoes > before, "independent upstream must receive the echo probe");
  await expectWeb(port, identity);
  router.send("exit");
});
