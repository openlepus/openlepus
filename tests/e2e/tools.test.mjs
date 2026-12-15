import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import test from "node:test";
import { pathToFileURL } from "node:url";

test("only U-Boot C compilation can enter the shared object cache", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus-cc-");
  t.after(() => rmSync(root, { recursive: true, force: true }));
  for (const command of ["ccache", "cross-gcc"]) {
    writeFileSync(root + "/" + command, '#!/bin/sh\necho "' + command + ' $@"\n', { mode: 0o700 });
  }
  for (const [args, cached] of [
    [["-c", "cmd/bootefi.c", "-o", "cmd/bootefi.o"], true],
    [["-c", "cmd/openlepus_rescue.S"], false],
    [["-E", "cmd/bootefi.c"], false],
    [["-dumpmachine"], false],
    [["-o", "u-boot", "cmd/bootefi.o"], false],
  ]) {
    const result = spawnSync("tools/uboot-cc.sh", args, {
      env: { PATH: root + ":" + process.env.PATH, CROSS_COMPILE: "cross-" },
      encoding: "utf8", timeout: 3000,
    });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout.trim(), (cached ? "ccache " : "") + "cross-gcc " + args.join(" "));
  }
});

test("the guest launcher rejects invalid arguments before starting QEMU", () => {
  for (const args of [["1023"], ["65536"], ["0x401"], ["8787", "127"],
    ["8787", "4097"], ["8787", ""], ["8787", "512", "extra"]]) {
    const result = spawnSync("tools/virt.sh", args, { encoding: "utf8", timeout: 3000 });
    assert.equal(result.status, 2);
    assert.match(result.stderr, /Usage: tools\/virt\.sh/);
  }
});

test("downloads publish only verified bytes and recheck cache hits without the network", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus-tools-");
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const source = root + "/local source";
  const cached = root + "/cached file";
  const contents = "fixture\n";
  const digest = createHash("sha256").update(contents).digest("hex");
  const run = () => spawnSync("tools/lib/download.sh",
    [cached, digest, pathToFileURL(source).href], { encoding: "utf8", timeout: 3000 });
  writeFileSync(source, "corrupt");
  assert.equal(run().status, 1);
  assert.deepEqual(readdirSync(root), ["local source"]);
  writeFileSync(source, contents);
  assert.equal(run().status, 0);
  assert.equal(readFileSync(cached, "utf8"), contents);
  rmSync(source);
  assert.equal(run().status, 0);
  writeFileSync(cached, "corrupt");
  const rejected = run();
  assert.equal(rejected.status, 1);
  assert.match(rejected.stderr, /Checksum failed/);
  assert.deepEqual(readdirSync(root), ["cached file"]);
});
