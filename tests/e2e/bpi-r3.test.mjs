import assert from "node:assert/strict";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";
import { checkDevicePrograms } from "./device-archive.mjs";
import { bootR3, r3Identity } from "./bpi-r3.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, networkOnReload, wiredServices } from "./router-lab.mjs";
import { checkDeviceIdentity } from "./setup-card.mjs";

test("BPI-R3 boots from microSD and serves the wired dashboard with WAN unplugged", {timeout:240000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-r3-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const filename = buildPath(r3Identity, "boot.cpio");
  const archive = await readFile(filename);
  await checkDevicePrograms(dir, archive, r3Identity === "device-hardware" ? "board-init" : "device-init");
  const card = checkDeviceIdentity(r3Identity, archive);
  assert(!archive.includes("sbin/serial-rescue\0"), "regular TF image contains a serial login");
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port});
  const page = await admin(t, port, {services:wiredServices, router, identity:r3Identity, card});
  const network = await networkOnReload(page);
  if (r3Identity === "device-hardware") assert.equal(network.settings.wan_mode, "Dhcp");
  assert.equal(network.controller, "Current");
  assert.deepEqual(network.leases, []);
});
