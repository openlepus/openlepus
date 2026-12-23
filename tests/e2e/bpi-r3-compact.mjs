import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import test from "node:test";
import { crc32, gunzipSync } from "node:zlib";
import { buildPath } from "./artifacts.mjs";
import { checkFreshState, checkGPT } from "./bpi-r3-disk.mjs";

const mib = 1024 ** 2;
const sha = bytes => createHash("sha256").update(bytes).digest("hex");
const pins = readFileSync("platform/boards/bpi-r3/compact.sha256", "utf8").trim().split("\n");

for (const profile of ["rescue", "native-shell"]) {
  test("Compact SD " + profile, async t => {
    const dir = mkdtempSync(tmpdir() + "/compact-");
    t.after(() => rmSync(dir, {recursive:true, force:true}));
    const path = buildPath("bpi-r3/compact-" + profile + "-disk/sd.img");
    await checkGPT(path, 240*mib, {compact:true});
    checkFreshState(dir, path);
    const disk = readFileSync(path);
    const slice = (start, size) => disk.subarray(start, start + size);
    assert.deepEqual(pins, [
      sha(slice(34*512, 205204)) + "  bl2.img",
      sha(slice(13312*512, 1177284)) + "  u-boot.fip",
    ]);
    const rescue = profile === "rescue";
    for (const offset of [0x400000, 0x440000]) {
      const env = slice(offset, 0x40000);
      assert.equal(env.readUInt32LE(), crc32(env.subarray(5)));
      assert(env.includes("bootm 0x58000000"));
      assert.equal(env.includes("bootefi "), rescue);
    }
    const boot = buildPath("bpi-r3/kernel/out/arch/arm64/boot");
    const dtb = readFileSync(boot + "/dts/mediatek/mt7986a-bananapi-bpi-r3-sd.dtb");
    if (rescue) {
      const efi = readFileSync(buildPath("rescue.efi"));
      assert(slice(12*mib, efi.length).equals(efi));
      assert(slice(20*mib, dtb.length).equals(dtb));
    } else {
      assert(slice(12*mib, 10*mib).every(byte => byte === 0));
    }
    const fit = slice(64*mib, disk.readUInt32BE(64*mib + 4));
    assert(fit.length <= 8*mib);
    const itb = dir + "/router.itb";
    writeFileSync(itb, fit);
    // The inline data property length precedes the name offset and value.
    function payload(name, prefix) {
      const start = fit.indexOf(prefix);
      assert(start >= 12 && fit.readUInt32BE(start-12) === 3);
      const data = fit.subarray(start, start + fit.readUInt32BE(start-8));
      const hash = execFileSync("fdtget", ["-t", "bx", itb, "/images/" + name + "/hash-1", "value"],
        {encoding:"utf8"}).trim().split(/\s+/).map(x => x.padStart(2, "0")).join("");
      assert.equal(sha(data), hash, name);
      return data;
    }
    const kernel = payload("kernel", Buffer.from("1f8b08000000000000ff", "hex"));
    assert(gunzipSync(kernel, {maxOutputLength:64*mib}).equals(readFileSync(boot + "/Image")));
    const archive = readFileSync(buildPath(rescue ? "device-tf-local" : "device-tf-local-native-shell", "boot.cpio"));
    const gz = execFileSync("gzip", ["-n", "-3", "-c"], {input:archive, maxBuffer:8*mib});
    assert(payload("ramdisk", gz).equals(gz));
    assert(payload("dtb", dtb).equals(dtb));
  });
}
