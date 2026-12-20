import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {setTimeout as delay} from "node:timers/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {bootR3, checkHardwareLayout} from "./bpi-r3.mjs";
import {loopbackPort} from "./loopback.mjs";
import {checkDeviceIdentity} from "./setup-card.mjs";
import {expectWeb} from "./web-api.mjs";

test("native maintenance keeps WAN renewal, gateway probing and Web available", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-wan-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const identity = "device-hardware-native-shell";
  const archive = await readFile(buildPath(identity, "boot.cpio"));
  checkHardwareLayout(archive);
  checkDeviceIdentity(identity, archive);
  if (process.env.OPENLEPUS_EXPECT_NO_BUSYBOX === "1") {
    const entries = execFileSync("cpio", ["-it", "--quiet"], {input:archive, encoding:"utf8"}).trim().split("\n");
    assert(!entries.includes("bin/busybox"), "device archive contains BusyBox");
  }
  const password = (await readFile(buildPath(identity, "serial-password"), "utf8")).trim();
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port, serialRescue:true, nativeShell:true, wanDhcp:true, echoPeer:true});
  for (let i = 0; i < 900 && router.upstream.acks < 2; i++) await delay(50);
  assert(router.upstream.acks >= 2, "independent upstream must receive acquisition and renewal requests");
  assert(router.upstream.gatewayEchoes > 0, "controller gateway probe must reach the independent upstream");
  await expectWeb(port, identity);
  const wake = setInterval(() => router.send(""), 500);
  try { router.send(""); await router.expect(/login: /, 15000); } finally { clearInterval(wake); }
  router.send("root");
  await router.expect(/Password: /, 5000);
  router.send(password);
  await router.expect(/lepus> /, 10000);
  const before = router.upstream.echoes;
  router.send("ping 192.0.2.2");
  await router.expect(/Reply from 192\.0\.2\.2: \d+ ms/, 10000);
  await router.expect(/lepus> /, 5000);
  assert(router.upstream.echoes > before, "independent upstream must receive the echo probe");
  await expectWeb(port, identity);
  router.send("exit");
});
