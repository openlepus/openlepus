import {pathToFileURL} from "node:url";
import { createHash } from "node:crypto";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import { buildPath } from "./artifacts.mjs";
import { auditBusybox, readNewc } from "./image-busybox-audit.mjs";
import {checkCommandArchive} from "./command-archive.mjs";

// A build token identifies the packaged application. It grants no slot or
// update authority. Check against the actual linked bytes, not a checkout.
export function tfBuild(entries) {
  const file = entries.get("/etc/release");
  assert(file && file.mode === 0o100444 && file.nlink === 1, "missing or writable TF build label");
  const label = file.data.toString("utf8");
  assert(/^[A-Za-z0-9_.-]{1,23}-[0-9a-f]{16}\n$/.test(label), "invalid TF build label");
  const inode = entries.get("/sbin/lepus").inode;
  const binary = [...entries.values()].find(entry => entry.inode === inode && entry.data.length);
  const prefix = createHash("sha256").update(binary.data).digest("hex").slice(0,16);
  assert(label.endsWith("-" + prefix + "\n"), "TF application does not match build label");
  return label.trimEnd();
}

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

// Account for everything left after checking the command catalog and pinned
// system files. Keep this inventory independent of the image recipe. A new
// file, including a non-executable backup, needs an explicit review.
export async function checkTfContents({entries, accounted}, {maintenance = false} = {}) {
  const remaining = new Set(entries.keys());
  for (const name of accounted) remaining.delete(name);
  for (const entry of entries.values()) {
    assert(entry.uid === 0 && entry.gid === 0, "unexpected TF archive owner");
    assert(!entry.data.includes("-----BEGIN "), "unexpected PEM in TF archive");
  }
  function check(name, mode, data = Buffer.alloc(0)) {
    assert(remaining.delete(name), "missing TF entry " + name);
    const entry = entries.get(name);
    assert.equal(entry.mode, mode, "wrong TF mode " + name);
    assert.equal(entry.nlink, (mode & 0o170000) === 0o040000 ? 2 : 1, name);
    assert(entry.data.equals(data), "wrong TF payload " + name);
  }
  for (const dir of ["bin", "dev", "etc", "lib", "run", "sbin", "usr", "usr/bin",
    "usr/lib", "usr/sbin", "usr/share", "usr/share/licenses",
    "usr/share/licenses/moonnetlink", "var", "www"]) check("/" + dir, 0o040755);
  for (const dir of ["/sys", "/proc"]) check(dir, 0o040555);
  for (const dir of ["/state", "/run/wifi"]) check(dir, 0o040700);
  check("/tmp", 0o041777);
  check("/etc/tf-local", 0o040500);
  check("/etc/release", 0o100444, Buffer.from(tfBuild(entries) + "\n"));
  check("/dev/console", 0o020600);
  const console = entries.get("/dev/console");
  assert(console.rdevMajor === 5 && console.rdevMinor === 1, "wrong TF console device");
  check("/var/run", 0o120777, Buffer.from("/run\0"));
  for (const suffix of ["crt", "key"]) {
    check("/etc/admin." + suffix, 0o120777, Buffer.from("/run/device/server." + suffix + "\0"));
  }
  for (const name of ["lepus-layout", "tf-operations"]) {
    check("/etc/" + name, 0o100444, Buffer.from("board\n"));
  }
  check("/etc/group", 0o100644, await readFile("platform/linux/lab.group"));
  let passwd = await readFile("platform/linux/lab.passwd", "utf8");
  if (maintenance) {
    check("/etc/securetty", 0o100644, Buffer.from("ttyS0\n"));
    check("/etc/lepus-native-shell", 0o100444, Buffer.from("1\n"));
    assert.match(passwd, /^root:x:0:0:root:\/:\/bin\/false$/m);
    passwd = passwd.replace("root:x:0:0:root:/:/bin/false", "root:x:0:0:root:/:/bin/lsh");
  }
  check("/etc/passwd", 0o100644, Buffer.from(passwd));
  for (const name of ["bridge.js", "transfer.js", "gateway.webp", "mark.webp", "icons.svg"]) {
    check("/www/" + name, 0o100644, await readFile("apps/dashboard/public/" + name));
  }
  for (const name of ["style.css", "tf-en.html", "tf-zh-CN.html"]) {
    check("/www/" + name, 0o100644, await readFile(buildPath("pages", name)));
  }
  check("/www/web.wasm", 0o100644,
    await readFile(buildPath("wasm-gc/release/build/openlepus/dashboard/dashboard.wasm")));
  assert.equal(remaining.size, 0, "unexpected TF archive entries");
}

// The emulator may inject faults into PID 1, never into the device services.
export async function checkDevicePrograms(dir, archive, program, {tf = false} = {}) {
  const entries = checkHardwareLayout(archive);
  assert.equal(entries.includes("etc/tf-operations"), tf, "TF operations marker");
  assert.equal(entries.includes("etc/tf-local"), tf, "local TF identity profile");
  const page = tf ? "tf" : "router";
  assert.deepEqual(entries.filter(name => /^www\/.*\.html$/.test(name)).sort(),
    ["www/" + page + "-en.html", "www/" + page + "-zh-CN.html"], "direct device pages");
  const inventory = await checkCommandArchive(archive, "production", program);
  if (tf) await checkTfContents(inventory);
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

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const sizes = await productionSizes(process.argv[2]);
    for (const [key, value] of Object.entries(sizes)) console.log(key, value);
  } catch {
    console.error("Production archive, dependencies or identity profile mismatch");
    process.exitCode = 1;
  }
}
