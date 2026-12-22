import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {buildPath} from "./artifacts.mjs";
import {checkSystemFiles, systemFiles} from "./system-libraries.mjs";
import {gunzipSync} from "node:zlib";
import {auditBusybox, readNewc} from "./image-busybox-audit.mjs";

// Check the complete archive before selective cpio extraction can hide aliases.
// gen_init_cpio puts the payload on one member of each hard-link group.
function checkGroup(entries, paths, binary) {
  const first = entries.get(paths[0]);
  assert(first, paths[0]);
  const group = Array.from(entries.values()).filter(e => e.inode === first.inode);
  assert.deepEqual(group.map(e => e.name).sort(), [...paths].sort(), paths[0]);
  for (const entry of group) {
    assert.equal(entry.mode, 0o100755, entry.name);
    assert.equal(entry.nlink, paths.length, entry.name);
  }
  const payloads = group.filter(e => e.data.length);
  assert.equal(payloads.length, 1, paths[0]);
  assert(payloads[0].data.equals(binary), "wrong executable for " + paths[0]);
}

export function checkCommandEntries(entries, commands, lepus, init, legacy) {
  const allowed = [...commands, "/sbin/init", "/sbin/nft"];
  if (legacy) allowed.push("/usr/bin/openssl");
  const installed = [...entries.keys()].filter(name => /^\/(usr\/)?s?bin\//.test(name));
  assert.deepEqual(installed.sort(), allowed.sort(), "command paths");
  checkGroup(entries, commands, lepus);
  checkGroup(entries, ["/init", "/sbin/init"], init);
}

export async function checkCommandArchive(archive, profile, program, legacy = false) {
  assert(["production", "maintenance", "development"].includes(profile));
  // Derive locations independently of the hardlinks.list used to build the image.
  const catalog = await readFile("apps/network/command_catalog/" + profile + "/help.tsv", "utf8");
  const admin = new Set(["network", "manager", "dhcpd", "dnsd", "httpd", "ntpd", "service"]);
  const commands = ["/sbin/lepus"];
  for (const row of catalog.trim().split("\n")) {
    const [name] = row.split("\t");
    commands.push((admin.has(name) ? "/sbin/" : "/bin/") + name);
  }
  const shared = profile === "production" ? "lepus" : "lepus-" + profile;
  const [lepus, init] = await Promise.all([shared, program].map(name =>
    readFile(buildPath("aarch64", name))));
  const entries = readNewc(archive);
  checkCommandEntries(entries, commands, lepus, init, legacy);
  const accounted = checkSystemFiles(entries, await systemFiles(legacy), commands);
  return {entries, accounted};
}

// Direct EFI sends the signed system through a separate streaming bundle.
// Check that the uploaded bytes contain the same system as the audited slot.
export async function checkInstalledCommands(base, profile, direct) {
  const slot = await readFile(base + ".olst");
  if (direct) {
    const bundle = await readFile(base + ".olup");
    const system = slot.subarray(256);
    assert(bundle.subarray(-system.length).equals(system), "stream and slot systems differ");
  }
  const archive = gunzipSync(slot.subarray(768 + Math.ceil(slot.readUInt32LE(260) / 512) * 512));
  assert.deepEqual(auditBusybox(archive), [], "installed system must not depend on BusyBox");
  await checkCommandArchive(archive, profile, "installed-init", !direct);
  return {slot, archive};
}
