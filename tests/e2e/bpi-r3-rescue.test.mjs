import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { mkdtemp, open, rm } from "node:fs/promises";
import test from "node:test";
import { bootR3, cardFor } from "./bpi-r3.mjs";
import { loopbackPort } from "./loopback.mjs";

assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "rescue");

async function preserved(file) {
  const sum = createHash("sha256"), mib = 1024 * 1024;
  // Includes BL2, both environments, Factory, FIP, Rescue and its own DTB,
  // plus the state partition holding settings and saved leases.
  for (const [start, length] of [[0, 64 * mib], [512 * mib, 32 * mib]]) {
    for await (const bytes of createReadStream(file, {start, end:start + length - 1})) sum.update(bytes);
  }
  return sum.digest("hex");
}

test("BPI-R3 automatically serves Web Rescue from the same TF card after a damaged Linux image", {timeout:120000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-r3-rescue-");
  const file = await cardFor(dir);
  let before, router;
  t.after(async () => {
    try {
      await router?.stop();
      if (before) assert.equal(await preserved(file), before, "Rescue changed protected card regions");
    } finally {
      await rm(dir, {recursive:true, force:true});
    }
  });
  const disk = await open(file, "r+");
  try {
    const offset = 64 * 1024 * 1024 + 56, magic = Buffer.alloc(4);
    assert.equal((await disk.read(magic, 0, 4, offset)).bytesRead, 4);
    assert(magic.equals(Buffer.from([0x41, 0x52, 0x4d, 0x64])));
    await disk.write(Buffer.alloc(4), 0, 4, offset);
  } finally {
    await disk.close();
  }
  before = await preserved(file);
  const port = await loopbackPort();
  router = await bootR3(t, dir, {rescue:true, port});
  const origin = "http://127.0.0.1:" + port;
  for (const path of ["/", "/en"]) {
    const reply = await fetch(origin + path, {signal:AbortSignal.timeout(10000)});
    assert.equal(reply.status, 200);
    assert.match(await reply.text(), /data-state="unsupported"/);
  }
  for (const path of ["/diagnostics.js", "/diagnostics.wasm"]) {
    const reply = await fetch(origin + path, {signal:AbortSignal.timeout(10000)});
    assert.equal(reply.status, 200);
    const bytes = Buffer.from(await reply.arrayBuffer());
    assert(bytes.length > 0);
    if (path.endsWith(".wasm")) assert(bytes.subarray(0, 4).equals(Buffer.from([0, 97, 115, 109])));
  }
  const denied = await fetch(origin + "/en/install", {method:"POST", body:"", signal:AbortSignal.timeout(10000)});
  assert([403, 405, 503].includes(denied.status), "read-only Rescue accepted installation");
  router.mark("read-only Rescue verified over HTTP");
});
