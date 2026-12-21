import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFile, stat } from "node:fs/promises";
import { buildPath } from "./artifacts.mjs";
import { auditBusybox, readNewc } from "./image-busybox-audit.mjs";
import {checkCommandArchive} from "./command-archive.mjs";

// Device images must omit standalone services and lab programs.
export function checkHardwareLayout(archive) {
  // readNewc rejects duplicate names and checks the padding after TRAILER!!!.
  const paths = Array.from(readNewc(archive).keys(), name => name.slice(1));
  for (const path of ["init", "etc/lepus-layout", "sbin/lepus"]) assert(paths.includes(path), path);
  assert(paths.includes("sbin/nft"), "system firewall executable");
  assert(paths.includes("sbin") && paths.indexOf("sbin") < paths.indexOf("sbin/nft"), "firewall directory precedes its executable");
  assert(!paths.includes("usr/sbin/nft"), "obsolete firewall executable path");
  assert(!paths.some(p => /^(router|network|lab|observer|usr\/sbin\/(dnsmasq|lepus-.*))$/.test(p)));
  return paths;
}

// The emulator may inject faults into PID 1, never into the device services.
export async function checkDevicePrograms(dir, archive, program) {
  const entries = checkHardwareLayout(archive);
  await checkCommandArchive(archive, "production", program);
  assert.deepEqual(auditBusybox(archive), [], "device BusyBox inventory");
  assert(!entries.some(path => /(^|\/)(dnsmasq|lab|observer|hostapd|nginx|admin\.conf|https-trace)$/.test(path)));
  assert(!entries.includes("bin/lsh"), "production image must not install lsh");
  const links = ["sbin/lepus", "sbin/network", "sbin/manager", "sbin/httpd", "sbin/dhcpd", "sbin/dnsd", "sbin/ntpd"];
  for (const link of links) assert(entries.includes(link), link);
  execFileSync("cpio", ["-id", "--quiet", ...links, "init", "sbin/init", "etc/lepus-layout"], {cwd:dir, input:archive});
  const image = await readFile(dir + "/sbin/lepus");
  assert.deepEqual(image, await readFile(buildPath("aarch64/lepus")), "production image must use production ELF");
  const canonical = await stat(dir + "/sbin/lepus");
  for (const link of links) {
    const entry = await stat(dir + "/" + link);
    assert.equal(entry.dev, canonical.dev, link);
    assert.equal(entry.ino, canonical.ino, link);
  }
  const [boot, init] = await Promise.all([stat(dir + "/init"), stat(dir + "/sbin/init")]);
  assert.equal(boot.dev, init.dev, "PID 1 hard-link filesystem");
  assert.equal(boot.ino, init.ino, "PID 1 hard-link inode");
  assert.equal(await readFile(dir + "/etc/lepus-layout", "utf8"), "board\n");
  assert.deepEqual(await readFile(dir + "/init"), await readFile(buildPath("aarch64", program)), program);
  assert.equal(archive.includes("watchdog lab:"), program === "watchdog-init", "serial fault controls");
}
