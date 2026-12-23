import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { open, readFile } from "node:fs/promises";
import { readFileSync, statSync } from "node:fs";
import { crc32, gunzipSync } from "node:zlib";
import { buildPath } from "./artifacts.mjs";

const mib = 1024 ** 2;
const env = {...process.env, LC_ALL:"C"};

// Extract p8 without mounting the image or logging its contents.
export function extractState(dir, disk) {
  const info = execFileSync("sgdisk", ["-i", "8", disk],
    {encoding:"utf8", env});
  assert.match(info, /^Partition name: 'state'$/m);
  const first = Number(info.match(/^First sector: (\d+) /m)?.[1]);
  const last = Number(info.match(/^Last sector: (\d+) /m)?.[1]);
  assert(Number.isSafeInteger(first) && first > 0 && last - first + 1 === 65536);
  const file = dir + "/state.ext4";
  execFileSync("dd", ["if=" + disk, "of=" + file, "bs=512", "skip=" + first,
    "count=65536", "status=none"]);
  assert.equal(statSync(file).size, 32 * 1024 * 1024);
  const inspect = request => execFileSync("debugfs", ["-R", request, file], {stdio:"pipe"});
  function entries(path) {
    return inspect("ls -p " + path).toString().trim().split("\n")
      .map(row => {
        const [, inode, mode, uid, gid, name] = row.split("/");
        assert(inode && mode && name !== undefined, "invalid debugfs listing");
        return {inode, mode, uid, gid, name};
      }).filter(({inode, name}) => inode !== "0" && name !== "." && name !== "..");
  }
  return {file, first, inspect, entries};
}

export function checkFreshState(dir, disk) {
  const {inspect, entries, file} = extractState(dir, disk);
  checkFreshExt4(file);
  const root = entries("/");
  assert(root.length === 2 && root.some(row => row.name === "identity" && row.mode === "100600") &&
    root.some(row => row.name === "lost+found" && row.mode === "040700"), "unexpected TF state");
  assert(root.every(row => row.uid === "0" && row.gid === "0"), "expected root-owned TF state");
  assert.equal(entries("/lost+found").length, 0);
  assert(inspect("cat /identity").equals(Buffer.from("OpenLepus TF fresh v1\n")), "expected fresh marker");
}

export async function checkGPT(path, size, {compact = false} = {}) {
  const report = execFileSync("sgdisk", ["--verify", path], {encoding:"utf8", env});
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
    const mbr = await read(0, 1);
    assert(mbr.subarray(0,446).every(byte => byte === 0), "unexpected MBR boot data");
    assert.equal(mbr[450], 0xee);
    assert.equal(mbr.readUInt32LE(454), 1);
    assert.equal(mbr.readUInt32LE(458), last);
    assert(mbr.subarray(462,510).every(byte => byte === 0), "unexpected hybrid MBR");
    assert.equal(mbr.readUInt16LE(510), 0xaa55);
    for (const [here, other, table] of [[1, last, 2], [last, 1, last - 32]]) {
      const header = await read(here, 1);
      assert.equal(header.toString("ascii", 0, 8), "EFI PART");
      assert.equal(header.readUInt32LE(12), 92);
      assert(header.subarray(92).every(byte => byte === 0), "unexpected GPT padding");
      assert.equal(header.readBigUInt64LE(24), BigInt(here));
      assert.equal(header.readBigUInt64LE(32), BigInt(other));
      assert.equal(header.readBigUInt64LE(72), BigInt(table));
      assert.equal(header.readUInt32LE(80), 128);
      assert.equal(header.readUInt32LE(84), 128);
    }
    const entries = await read(2, 32);
    assert(entries.equals(await read(last - 32, 32)), "GPT tables disagree");
    const extents = [
      [34, 8191], [8192, 9215], [9216, 13311], [13312, 21503],
      [24576, 90111], [90112, 131071],
      ...(compact ? [[131072, 163839], [163840, 229375]] : [[131072, 1048575], [1048576, 1114111]]),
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

// Inspect an extracted, unmounted fresh filesystem only. Require every free
// block to be accounted for even if the host's ext4 defaults change.
export function checkFreshExt4(path) {
  execFileSync("e2fsck", ["-fn", path], {env, stdio:"pipe"});
  const info = execFileSync("dumpe2fs", [path], {env, encoding:"utf8", stdio:"pipe"});
  const groups = info.match(/^Group [0-9]+: .*$/gm);
  assert(groups?.length && groups.every(group => /\bITABLE_ZEROED\b/.test(group)),
    "expected initialized TF inode tables in every block group");
  const size = Number(info.match(/^Block size:\s+(\d+)$/m)?.[1]);
  const expected = Number(info.match(/^Free blocks:\s+(\d+)$/m)?.[1]);
  assert(size >= 1024 && expected > 0);
  const image = readFileSync(path);
  const zero = Buffer.alloc(mib);
  let blocks = 0, previous = -1;
  for (const [, list] of info.matchAll(/^  Free blocks: (.+)$/gm)) {
    for (const range of list.split(", ")) {
      const [start, end = start] = range.split("-").map(Number);
      assert(start > previous && end >= start && (end+1)*size <= image.length);
      const limit = (end+1)*size;
      for (let at = start*size; at < limit; at += mib) {
        const chunk = image.subarray(at, Math.min(at+mib, limit));
        assert(chunk.equals(zero.subarray(0, chunk.length)), "unexpected data in free TF state blocks");
      }
      blocks += end-start+1;
      previous = end;
    }
  }
  assert.equal(blocks, expected, "incomplete TF free block inventory");
}

async function readAt(file, offset, buffer) {
  const {bytesRead} = await file.read(buffer, 0, buffer.length, offset);
  assert.equal(bytesRead, buffer.length, "short TF read");
  return buffer;
}

// Bound memory independently of the logical image size. Never include
// unexpected bytes in an assertion or diagnostic.
async function checkGap(file, start, end) {
  assert(start <= end, "overlapping TF payloads");
  const zero = Buffer.alloc(mib), buffer = Buffer.allocUnsafe(mib);
  for (let at = start; at < end; at += mib) {
    const n = Math.min(mib, end-at);
    const chunk = await readAt(file, at, buffer.subarray(0,n));
    assert(chunk.equals(zero.subarray(0,n)), "unexpected TF data in gap at offset " + at);
  }
}

function ramdisk(archive) {
  const gz = execFileSync("gzip", ["-n", "-3", "-c"], {input:archive, maxBuffer:128*mib});
  assert(gunzipSync(gz, {maxOutputLength:archive.length}).equals(archive), "TF archive round trip");
  const header = Buffer.alloc(64);
  header.writeUInt32BE(0x27051956);
  header.writeUInt32BE(gz.length, 12);
  header.writeUInt32BE(crc32(gz), 24);
  header.writeUInt32BE(0x05160301, 28);
  header.writeUInt32BE(crc32(header), 4);
  return Buffer.concat([header, gz]);
}

function environment(loads, generation) {
  const body = Buffer.alloc(0x40000);
  const commands = ["mmc dev 0 0"];
  for (const [offset, bytes, address] of loads) {
    const sector = (offset/512).toString(16);
    const count = Math.ceil(bytes.length/512).toString(16);
    commands.push(`mmc read ${address} 0x${sector} 0x${count}`);
  }
  commands.push("setenv bootargs console=ttyS0,115200 rdinit=/init OPENLEPUS_ROLE=router OPENLEPUS_WAN=wan OPENLEPUS_LAN=lan0",
    "booti 0x44000000 0x50000000 0x4c000000");
  body.write(["bootcmd="+commands.join(" && "), "bootdelay=0", "bootmenu_delay=0",
    "bootmenu_0=OpenLepus=run bootcmd", "bootmenu_default=0"].join("\0"), 5);
  body[4] = generation;
  body.writeUInt32LE(crc32(body.subarray(5)), 0);
  return body;
}

// Only the unbooted, raw 4 GiB TF template. Recovery and provisioned
// experiments have different environments and occupied regions.
export async function checkRawTf(path, archive) {
  const size = 4096*mib;
  await checkGPT(path, size);
  const boot = buildPath("bpi-r3/kernel/out/arch/arm64/boot");
  const dtb = await readFile(boot+"/dts/mediatek/mt7986a-bananapi-bpi-r3-sd.dtb");
  assert(!dtb.includes("mac-address\0"), "unexpected MAC property in local TF");
  const loads = [
    [64*mib, await readFile(boot+"/Image"), "0x44000000"],
    [128*mib, ramdisk(archive), "0x50000000"],
    [256*mib, dtb, "0x4c000000"],
  ];
  const file = await open(path, "r");
  try {
    let cursor = 34*512;
    async function expect(offset, bytes, label) {
      await checkGap(file, cursor, offset);
      const actual = await readAt(file, offset, Buffer.allocUnsafe(bytes.length));
      assert(actual.equals(bytes), "unexpected TF " + label);
      cursor = offset + bytes.length;
    }
    async function firmware(offset, length, digest) {
      await checkGap(file, cursor, offset);
      const data = await readAt(file, offset, Buffer.allocUnsafe(length));
      assert.equal(createHash("sha256").update(data).digest("hex"), digest);
      cursor = offset + length;
    }
    await firmware(0x4400, 0x32194, "bd2eb94919ddc47e448107a034106a7a1be60f471a9f4f3f230ecf48473cdf8f");
    await expect(4*mib, environment(loads, 1), "primary environment");
    await expect(4*mib+0x40000, environment(loads, 2), "secondary environment");
    await firmware(0x680000, 0x11f6c4, "2e029203fa5e7a593758879fe97a759e8cd6e9caa6e58743a603682d63d19692");
    for (const [offset, bytes, address] of loads) await expect(offset, bytes, "payload for "+address);
    await checkGap(file, cursor, 512*mib);
    // The separate ext4 checks cover p8 at 512–544 MiB.
    await checkGap(file, 544*mib, size-33*512);
  } finally {
    await file.close();
  }
}
