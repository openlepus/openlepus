import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import test from "node:test";
import { pathToFileURL } from "node:url";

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
