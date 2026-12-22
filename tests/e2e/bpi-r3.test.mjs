import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, open, readFile, rm, truncate } from "node:fs/promises";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";
import { checkDevicePrograms } from "./device-archive.mjs";
import { bootR3, cardFor, r3Identity } from "./bpi-r3.mjs";
import { checkColdTrace } from "./bpi-r3-trace.mjs";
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

async function checkGPT(path, size) {
  const report = execFileSync("sgdisk", ["--verify", path], {encoding:"utf8", env:{...process.env, LC_ALL:"C"}});
  assert.match(report, /No problems found/);
  const file = await open(path, "r");
  try {
    assert.equal((await file.stat()).size, size);
    const last = size / 512 - 1;
    const read = async (sector, count) => {
      const buffer = Buffer.alloc(count * 512);
      assert.equal((await file.read(buffer, 0, buffer.length, sector * 512)).bytesRead, buffer.length);
      return buffer;
    };
    for (const [here, other, table] of [[1, last, 2], [last, 1, last - 32]]) {
      const header = await read(here, 1);
      assert.equal(header.toString("ascii", 0, 8), "EFI PART");
      assert.equal(header.readBigUInt64LE(24), BigInt(here));
      assert.equal(header.readBigUInt64LE(32), BigInt(other));
      assert.equal(header.readBigUInt64LE(72), BigInt(table));
      assert.equal(header.readUInt32LE(80), 128);
      assert.equal(header.readUInt32LE(84), 128);
    }
    const entries = await read(2, 32);
    assert.deepEqual(entries, await read(last - 32, 32));
    const extents = [
      [34, 8191], [8192, 9215], [9216, 13311], [13312, 21503],
      [24576, 90111], [90112, 131071], [131072, 1048575], [1048576, 1114111],
    ];
    for (const [i, [start, end]] of extents.entries()) {
      assert.equal(entries.readBigUInt64LE(i * 128 + 32), BigInt(start));
      assert.equal(entries.readBigUInt64LE(i * 128 + 40), BigInt(end));
    }
    assert(entries.subarray(extents.length * 128).every(byte => byte === 0));
    return entries;
  } finally {
    await file.close();
  }
}

test("BPI-R3 hardware GPT relocation preserves all eight partitions on a larger card", {
  skip:r3Identity !== "device-hardware",
}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-gpt-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const disk = await cardFor(dir);
  const entries = await checkGPT(disk, 4 * 1024 ** 3);
  await truncate(disk, 8 * 1024 ** 3);
  execFileSync("sgdisk", ["--move-second-header", disk]);
  assert.deepEqual(await checkGPT(disk, 8 * 1024 ** 3), entries);
  // Compare from BL2 through the end of state, including the gaps.
  execFileSync("cmp", ["-i", String(34 * 512), "-n", String((1114112 - 34) * 512),
    buildPath("bpi-r3/hardware-disk/sd.img"), disk]);
});

test("one cold TF trace requires ordered boot, complete loads and service readiness", () => {
  const env = "Loading Environment from MMC... Reading from MMC(0)... OK";
  const start = [
    "F0: 102B 0000", "F5: 0000 0000", "NOTICE:  BL2: v2.13.0 (mt7986-sdmmc-ddr4)",
    "NOTICE:  WDT: Cold boot", "U-Boot 2025.10", env, env,
  ];
  const end = [
    "Starting kernel ...", "init: ready pid=1", "BPI-R3 microSD state and switch ports ready",
    "https ready", "routing ready wan=wan lan=lan0",
  ];
  const read = block => "MMC read: dev # 0, block # " + block + ", count 46 ... 46 blocks read: OK";
  const raw = [131072, 262144, 524288].map(read);
  const fit = [read(131072), ...["kernel", "ramdisk", "fdt"].flatMap(name => [
    "## Loading " + name + " (any) from FIT Image at 58000000 ...",
    "   Verifying Hash Integrity ... sha256+ OK",
  ])];
  const capture = lines => Buffer.from(lines.join("\r\n"));
  for (const [profile, loads] of [["raw", raw], ["fit", fit]]) {
    const lines = [...start, ...loads, ...end];
    checkColdTrace(profile, capture(lines));
    const wired = "Wired device " + "a".repeat(32) + " certificate SHA256 " + "b".repeat(64);
    const at = lines.indexOf("init: ready pid=1") + 1;
    const local = input => checkColdTrace(profile, capture(input), {local:true});
    assert.equal(local(lines.toSpliced(at, 0, wired))[1], "a".repeat(32));
    assert.throws(() => local(lines), /wired identity|UART event/);
    assert.throws(() => local(lines.toSpliced(at - 1, 0, wired)));
    assert.throws(() => local(lines.toSpliced(at, 0, wired, wired)));
    assert.throws(() => local(lines.toSpliced(at, 0, wired.slice(0, -1))));
    assert.throws(() => local([...lines.toSpliced(at, 0, wired), "Kernel panic - not syncing"]));
    const split = ["Loading Environment from MMC... unable to read ssr",
      "unable to read ssr", "Reading from redundant MMC(0)... OK"];
    checkColdTrace(profile, capture(lines.toSpliced(start.indexOf(env), 1, ...split)));
    assert.throws(() => checkColdTrace(profile, capture(lines.toSpliced(start.indexOf(env), 1, ...split.slice(1)))));
    assert.throws(() => checkColdTrace(profile, capture(lines.toSpliced(start.indexOf(env), 1, split[0], "MMC read failed", split[2]))));
    for (let i = 0; i < lines.length; i++) {
      assert.throws(() => checkColdTrace(profile, capture(lines.toSpliced(i, 1))));
    }
    assert.throws(() => checkColdTrace(profile, capture([...lines, ...lines])));
    assert.throws(() => checkColdTrace(profile, capture([...start, ...loads.toReversed(), ...end])));
    assert.throws(() => checkColdTrace(profile, capture([...start, read(131072).replace("46 blocks", "4 blocks"), ...loads.slice(1), ...end])));
    for (const reason of ["MT7986>", "TFTP from server", "ERROR: MSDC: timeout", "System halt!", "Bad Data Hash"]) {
      assert.throws(() => checkColdTrace(profile, capture([...start, reason + " private", ...loads, ...end])),
        error => !error.message.includes("private") && /UART event|MMC command/.test(error.message));
    }
  }
  assert.throws(() => checkColdTrace("raw", capture([...start, ...fit, ...end])));
  assert.throws(() => checkColdTrace("fit", capture([...start, ...raw, ...end])));
  assert.throws(() => checkColdTrace("raw", Buffer.alloc(512 * 1024 + 1)), /too large/);
});
