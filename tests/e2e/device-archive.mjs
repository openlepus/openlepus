import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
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

function checkLocalIdentity(archive) {
  const files = readNewc(archive);
  for (const [name, entry] of files) {
    assert(!/setup\.html|admin\.users|serial-rescue/.test(name));
    assert(!entry.data.toString("ascii", 0, 80).includes("-----BEGIN "));
  }
  for (const suffix of ["crt", "key"]) {
    const entry = files.get("/etc/admin." + suffix);
    assert.equal(entry.mode & 0o170000, 0o120000);
    assert.equal(entry.data.toString().replace(/\0$/, ""), "/run/device/server." + suffix);
  }
}

// The emulator may inject faults into PID 1, never into the device services.
export async function checkDevicePrograms(dir, archive, program, {tf = false} = {}) {
  const entries = checkHardwareLayout(archive);
  assert.equal(entries.includes("etc/tf-operations"), tf, "TF operations marker");
  assert.equal(entries.includes("etc/tf-local"), tf, "local TF identity profile");
  if (tf) checkLocalIdentity(archive);
  const page = tf ? "tf" : "router";
  assert.deepEqual(entries.filter(name => /^www\/.*\.html$/.test(name)).sort(),
    ["www/" + page + "-en.html", "www/" + page + "-zh-CN.html"], "direct device pages");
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

// Count each newc payload once, even if the writer emits data on the last link.
// Never print archive entries or their contents in the size report.
export function payloadSizes(entries) {
  const groups = new Map();
  let files = 0;
  for (const entry of entries.values()) {
    if ((entry.mode & 0o170000) !== 0o100000) continue;
    files++;
    const group = groups.get(entry.inode) ?? {names:[], bytes:0, links:entry.nlink};
    assert.equal(group.links, entry.nlink, "inconsistent hard link count");
    if (entry.data.length) {
      assert(!group.bytes, "duplicate hard link payload");
      group.bytes = entry.data.length;
    }
    group.names.push(entry.name);
    groups.set(entry.inode, group);
  }
  const result = {files, inodes:groups.size, payload:0, web:0, nft:0};
  for (const {names, bytes, links} of groups.values()) {
    assert.equal(names.length, links, "incomplete hard link group");
    result.payload += bytes;
    if (names.some(name => name.startsWith("/www/"))) result.web += bytes;
    // checkCommandArchive verifies every packaged executable and library.
    for (const name of names) {
      if (name === "/sbin/nft" || /^\/(usr\/)?lib\//.test(name)) {
        result.nft += bytes;
        result["firewall." + name.split("/").at(-1)] = bytes;
        break;
      }
    }
  }
  return result;
}

export async function productionSizes(profile = "hardware") {
  assert(["hardware", "tf-local"].includes(profile));
  const archive = await readFile(buildPath("device-" + profile, "boot.cpio"));
  const dir = await mkdtemp("/tmp/openlepus-size-");
  try {
    await checkDevicePrograms(dir, archive, "board-init", {tf:profile === "tf-local"});
  } finally {
    await rm(dir, {recursive:true, force:true});
  }
  if (profile === "hardware") {
    const {checkDeviceIdentity} = await import("./setup-card.mjs");
    checkDeviceIdentity("device-hardware", archive);
  }
  return payloadSizes(readNewc(archive));
}
