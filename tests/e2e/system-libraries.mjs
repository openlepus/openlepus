import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {readFile} from "node:fs/promises";
import {buildPath} from "./artifacts.mjs";
import {sha} from "./public-archive.mjs";

// Compare the installed bytes with regular files in the pinned packages.
// The image recipe follows SONAME links in a shared extraction directory.
const network = [
  ["musl", "lib/ld-musl-aarch64.so.1"],
  ["nftables", "usr/sbin/nft", "/sbin/nft"],
  ["nftables", "usr/lib/libnftables.so.1.1.0", "/usr/lib/libnftables.so.1"],
  ["gmp", "usr/lib/libgmp.so.10.5.0", "/usr/lib/libgmp.so.10"],
  ["jansson", "usr/lib/libjansson.so.4.14.1", "/usr/lib/libjansson.so.4"],
  ["libmnl", "usr/lib/libmnl.so.0.2.0", "/usr/lib/libmnl.so.0"],
  ["libncursesw", "usr/lib/libncursesw.so.6.5", "/usr/lib/libncursesw.so.6"],
  ["libnftnl", "usr/lib/libnftnl.so.11.6.0", "/usr/lib/libnftnl.so.11"],
  ["readline", "usr/lib/libreadline.so.8.3", "/usr/lib/libreadline.so.8"],
];
const legacyVerifier = [
  ["openssl", "usr/bin/openssl"],
  ["libcrypto3", "usr/lib/libcrypto.so.3"],
  ["libssl3", "usr/lib/libssl.so.3"],
];

export async function systemFiles(legacy) {
  const pins = (await readFile("platform/linux/lab.sha256", "utf8")).trim()
    .split("\n").map(line => line.split(/\s+/));
  const files = new Map();
  for (const [pkg, source, target = "/" + source] of legacy ? network.concat(legacyVerifier) : network) {
    const matches = pins.filter(([, name]) => name?.startsWith(pkg + "-"));
    assert.equal(matches.length, 1, pkg);
    const [[digest, name]] = matches;
    assert(/^[\w.+-]+\.apk$/.test(name), pkg);
    const input = await readFile(buildPath("apk", name));
    assert.equal(sha(input), digest, name);
    const data = execFileSync("tar", ["--warning=no-unknown-keyword", "-ixOz", source],
      {input, maxBuffer:16 * 1024 * 1024});
    assert(data.length, source);
    files.set(target, {mode:0o100755, data});
  }
  const license = "third_party/moonnetlink/LICENSE";
  files.set("/usr/share/licenses/moonnetlink/LICENSE", {mode:0o100644, data:await readFile(license)});
  files.set("/lib/libc.musl-aarch64.so.1", {mode:0o120777, data:Buffer.from("ld-musl-aarch64.so.1\0")});
  return files;
}

export function checkSystemFiles(entries, expected, commands) {
  const accounted = new Set([...commands, "/init", "/sbin/init", ...expected.keys()]);
  const inodes = new Set();
  for (const [path, {mode, data}] of expected) {
    const file = entries.get(path);
    assert(file, "missing " + path);
    assert.equal(file.mode, mode, path);
    assert.equal(file.nlink, 1, path);
    assert(!inodes.has(file.inode), "shared system inode " + path);
    inodes.add(file.inode);
    assert(file.data.equals(data), "wrong payload for " + path);
  }
  for (const [path, file] of entries) {
    if (accounted.has(path)) continue;
    assert(!inodes.has(file.inode), "shared system inode " + path);
    const regular = (file.mode & 0o170000) === 0o100000;
    const elf = file.data.length >= 4 && file.data.readUInt32BE(0) === 0x7f454c46;
    const executable = regular && ((file.mode & 0o111) || elf);
    assert(!executable && !/^\/(usr\/)?lib\//.test(path), "unexpected system file " + path);
  }
  return accounted;
}
