import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash, generateKeyPairSync, verify } from "node:crypto";
import {
  chmodSync, closeSync, existsSync, mkdirSync, mkdtempSync, openSync, readFileSync, rmSync,
  statSync, truncateSync, writeFileSync, writeSync,
} from "node:fs";
import { tmpdir } from "node:os";
import test from "node:test";

function workspace(t) {
  const dir = mkdtempSync(tmpdir() + "/openlepus image | ");
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

function image(...args) {
  // Match the private build directories used by the firmware and layout tools.
  return spawnSync("bash", ["-c", 'umask 077; exec moon run tools/image.mbtx -- "$@"', "image", ...args],
    { encoding: "utf8", timeout: 30000 });
}

function digest(bytes) {
  return createHash("sha256").update(bytes).digest();
}

test("provision preserves the seed and orders nonempty sectors across filesystem boundaries", t => {
  const dir = workspace(t);
  mkdirSync(dir + "/installer");
  const key = "-----BEGIN PUBLIC KEY-----\nabc/+\n-----END PUBLIC KEY-----\n";
  const code = "0123456789abcdef";
  writeFileSync(dir + "/update.pub", key.replaceAll("\n", "\r\n"));
  writeFileSync(dir + "/approval", code + "\n");
  writeFileSync(dir + "/device", Buffer.alloc(65536, 9));
  writeFileSync(dir + "/mbr", Buffer.alloc(512, 254));
  for (const [name, size] of [["data", 16 << 20], ["settings", 32 << 20]]) {
    const path = dir + "/" + name;
    const fd = openSync(path, "w");
    writeSync(fd, Buffer.alloc(512, 1));
    writeSync(fd, Buffer.alloc(512, 2), 0, 512, size - 512);
    closeSync(fd);
  }
  const run = () => image("provision", dir, dir);
  for (const name of ["seed.h", "approval.h", "installer/anchor.mbt"]) {
    writeFileSync(dir + "/" + name, "old");
    chmodSync(dir + "/" + name, 0o644);
  }
  const result = run();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(readFileSync(dir + "/installer/anchor.mbt", "utf8"),
    "///|\nlet trust_anchor : String = " + JSON.stringify(key) + "\n");
  assert.equal(readFileSync(dir + "/approval.h", "utf8"),
    "static const unsigned char approval[16] = {" + Buffer.from(code).join(",") + "};\n");
  const seed = [
    "static const unsigned char device[65536] = {\n" + ("9,".repeat(512) + "\n").repeat(128) + "};",
    "static const unsigned char mbr[512] = {\n" + "254,".repeat(512) + "\n};",
    "static const struct { unsigned lba; unsigned char data[512]; } filesystems[] = {",
    ...[2048, 34815, 34816, 100351].map((lba, i) =>
      "{" + lba + ",{" + Buffer.alloc(512, 1 + i % 2).join(",") + "}},"),
    "};\n",
  ].join("\n");
  assert.deepEqual(digest(readFileSync(dir + "/seed.h")), digest(seed));
  for (const name of ["seed.h", "approval.h", "installer/anchor.mbt"]) {
    assert.equal(statSync(dir + "/" + name).mode & 0o777, 0o600);
  }

  truncateSync(dir + "/settings", (32 << 20) - 1);
  assert.match(run().stderr, /Unexpected size for settings/);
  assert.deepEqual(digest(readFileSync(dir + "/seed.h")), digest(seed));
  writeFileSync(dir + "/approval", code.toUpperCase());
  const bad = run();
  assert.match(bad.stderr, /Expected per-device approval code/);
  assert.ok(!bad.stderr.includes(code.toUpperCase()));
  writeFileSync(dir + "/update.pub", "invalid");
  assert.match(run().stderr, /Expected an RSA public key/);
});

test("sign preserves EFI and direct slots and authenticates the complete OLUP block table", t => {
  const dir = workspace(t);
  const { publicKey, privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  writeFileSync(dir + "/signing.pem", privateKey.export({ type: "pkcs8", format: "pem" }), { mode: 0o600 });
  const block = 128 * 1024;
  const kernel = Buffer.alloc(block + 1, 0x4b);
  const archive = Buffer.alloc(512, 0x41);
  writeFileSync(dir + "/kernel", kernel);
  writeFileSync(dir + "/archive", archive);
  const version = "test_2.1";
  const run = mode => image("sign", dir + "/kernel", dir + "/archive", version, dir, dir, mode);
  const output = dir + "/" + version;
  const header = Buffer.alloc(512);
  header.write("OLST");
  header.writeUInt32LE(kernel.length, 4);
  header.writeUInt32LE(archive.length, 8);
  header.write("virt-a64", 12);
  for (const mode of ["--efi", "--direct"]) {
    const result = run(mode);
    assert.equal(result.status, 0, result.stderr);
    if (mode === "--direct") {
      header.write("OLIM", 20);
      digest(kernel).copy(header, 32);
      digest(archive).copy(header, 64);
      header.write(version, 96);
    }
    const system = Buffer.concat([header, kernel, Buffer.alloc(511), archive]);
    const slot = readFileSync(output + ".olst");
    assert.equal(statSync(output + ".olst").mode & 0o777, 0o600);
    assert.deepEqual(digest(slot.subarray(256)), digest(system));
    assert.ok(verify("sha256", system, publicKey, slot.subarray(0, 256)));
    if (mode === "--efi") {
      assert.ok(!existsSync(output + ".olup"));
      continue;
    }
    const manifest = Buffer.concat([Buffer.from("OLUP"), header.subarray(4),
      digest(system.subarray(0, block)), digest(system.subarray(block))]);
    const stream = readFileSync(output + ".olup");
    assert.equal(statSync(output + ".olup").mode & 0o777, 0o600);
    assert.deepEqual(stream.subarray(256, 256 + manifest.length), manifest);
    assert.deepEqual(stream.subarray(256 + manifest.length), slot.subarray(256));
    assert.ok(verify("sha256", manifest, publicKey, stream.subarray(0, 256)));
  }
  for (const length of [0, 513, (31 << 20) + 512]) {
    truncateSync(dir + "/archive", length);
    assert.match(run("--direct").stderr, /Invalid kernel or padded archive size/);
  }
  truncateSync(dir + "/archive", 512);
  for (const length of [0, (16 << 20) + 1]) {
    truncateSync(dir + "/kernel", length);
    assert.match(run("--efi").stderr, /Invalid kernel or padded archive size/);
  }
});
