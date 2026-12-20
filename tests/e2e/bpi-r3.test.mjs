import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";
import { auditBusybox } from "./image-busybox-audit.mjs";
import { bootR3, checkHardwareLayout, r3Identity } from "./bpi-r3.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, networkOnReload, wiredServices } from "./router-lab.mjs";
import { checkDeviceIdentity } from "./setup-card.mjs";

test("BPI-R3 boots from microSD and serves the wired dashboard with WAN unplugged", {timeout:240000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-r3-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const archive = await readFile(buildPath(r3Identity, "boot.cpio"));
  const entries = execFileSync("cpio", ["-it", "--quiet"], {input:archive, encoding:"utf8"}).split("\n");
  assert.deepEqual(auditBusybox(archive), [], "device BusyBox inventory");
  if (r3Identity === "device-hardware") {
    checkHardwareLayout(archive);
    assert(!entries.includes("bin/lsh"), "production image must not install lsh");
    const links = ["sbin/lepus", "sbin/network", "sbin/manager", "sbin/httpd", "sbin/dhcpd", "sbin/dnsd", "sbin/ntpd"];
    for (const link of links) assert(entries.includes(link), link);
    execFileSync("cpio", ["-id", "--quiet", ...links], {cwd:dir, input:archive});
    const image = await readFile(dir + "/sbin/lepus");
    assert.deepEqual(image, await readFile(buildPath("aarch64/lepus")), "production image must use production ELF");
    const canonical = await stat(dir + "/sbin/lepus");
    for (const link of links) {
      const entry = await stat(dir + "/" + link);
      assert.equal(entry.dev, canonical.dev, link);
      assert.equal(entry.ino, canonical.ino, link);
    }
    execFileSync("cpio", ["-id", "--quiet", "init", "sbin/init"], {cwd:dir, input:archive});
    const [boot, init] = await Promise.all([stat(dir + "/init"), stat(dir + "/sbin/init")]);
    assert.equal(boot.dev, init.dev, "PID 1 hard-link filesystem");
    assert.equal(boot.ino, init.ino, "PID 1 hard-link inode");
  }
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
