import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { mkdtemp, open, rm } from "node:fs/promises";
import { createConnection } from "node:net";
import test from "node:test";
import { bootR3, cardFor, coldTf } from "./bpi-r3.mjs";
import { loopbackPort } from "./loopback.mjs";
import { checkRescueAssets } from "./rescue-assets.mjs";

const target = process.env.OPENLEPUS_BPI_R3_TARGET;
assert(["rescue", "tf-local-rescue", "uboot-rescue"].includes(target));
const standalone = target === "uboot-rescue";

async function verifyEthernet(path) {
  const mac = Buffer.from([2, 0, 0, 0, 0, 23]);
  const ip = Buffer.from([10, 0, 2, 23]);
  const rescue = Buffer.from([10, 0, 2, 15]);
  const record = Buffer.alloc(64);
  record.writeUInt32BE(60);
  const request = record.subarray(4);
  request.fill(255, 0, 6);
  mac.copy(request, 6);
  Buffer.from("08060001080006040001", "hex").copy(request, 12);
  mac.copy(request, 22);
  ip.copy(request, 28);
  rescue.copy(request, 38);
  const link = createConnection(path);
  link.setTimeout(5000, () => link.destroy(Error("Rescue ARP reply timed out")));
  try {
    link.write(record);
    let pending = Buffer.alloc(0);
    for await (const chunk of link) {
      pending = Buffer.concat([pending, chunk]);
      while (pending.length >= 4) {
        const length = pending.readUInt32BE();
        assert(length <= 2048, "QEMU Ethernet frame length");
        if (pending.length < 4 + length) break;
        const frame = pending.subarray(4, 4 + length);
        pending = pending.subarray(4 + length);
        if (frame.length >= 42 && frame.readUInt16BE(12) === 0x0806 &&
            frame.readUInt16BE(20) === 2 && frame.subarray(28, 32).equals(rescue)) {
          assert.deepEqual(frame.subarray(0, 6), mac);
          assert.deepEqual(frame.subarray(32, 38), mac);
          assert.deepEqual(frame.subarray(38, 42), ip);
          return;
        }
      }
    }
    assert.fail("QEMU LAN closed before Rescue replied");
  } finally {
    link.destroy();
  }
}

async function preserved(file) {
  const sum = createHash("sha256"), mib = 1024 * 1024;
  for await (const bytes of createReadStream(file, {highWaterMark:mib})) sum.update(bytes);
  return sum.digest("hex");
}

test("BPI-R3 automatically serves Web Rescue from the same TF card after a damaged Linux image", {timeout:120000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-r3-rescue-");
  const file = await cardFor(dir);
  let before, router;
  t.after(async () => {
    try {
      await router?.stop();
      if (before) assert.equal(await preserved(file), before, "Rescue changed the card");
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
  if (standalone) {
    router = await bootR3(t, dir, {rescue:true});
    await verifyEthernet(dir + "/lan");
    router.mark("Rescue ARP request and reply verified on the LAN");
    await router.stop();
  }
  router = await bootR3(t, dir, {rescue:true, port, serialInput:standalone});
  await checkReadOnly(router, port);
});

test("BPI-R3 manual Web Rescue leaves a bootable card intact", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-r3-menu-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const file = await cardFor(dir);
  // Exercise a populated p8 here, while the fault case starts from a fresh card.
  const original = target === "tf-local-rescue" ? await coldTf(t, dir) : undefined;
  const before = await preserved(file);
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {rescue:true, manualRescue:true, serialInput:true, port});
  await checkReadOnly(router, port);
  await router.stop();
  assert.equal(await preserved(file), before, "manual Rescue changed the card");
  if (original) {
    const restored = await coldTf(t, dir);
    assert(restored.id === original.id && restored.pem === original.pem,
      "manual Rescue changed the local TF identity");
    return;
  }
  const linux = await bootR3(t, dir, {port:await loopbackPort()});
  await linux.stop();
});

async function checkReadOnly(router, port) {
  const origin = "http://127.0.0.1:" + port;
  const media = standalone ? "unavailable" : "unsupported";
  const facts = standalone ? ["uboot", "ethernet"] : ["uefi", "snp"];
  for (const path of ["/", "/en"]) {
    const reply = await fetch(origin + path, {signal:AbortSignal.timeout(10000)});
    assert.equal(reply.status, 200);
    const html = await reply.text();
    assert(html.includes(`<h1 data-state="${media}"`));
    for (const code of facts) assert(html.includes(`<dd data-state="${code}"`));
    assert.doesNotMatch(html, /<(?:button|input|form)\b/);
  }
  await checkRescueAssets(origin, false);
  const stream = await fetch(origin + "/events", {signal:AbortSignal.timeout(10000)});
  assert.equal(stream.status, 200);
  const reader = stream.body.pipeThrough(new TextDecoderStream()).getReader();
  let frame = "";
  while (!frame.includes("\n\n")) {
    const {value, done} = await reader.read();
    assert(!done);
    frame += value;
    assert(frame.length <= 192);
  }
  await reader.cancel();
  assert.equal(frame.split("\n\n")[0], "data: " + media + " idle");
  for (const path of ["/diagnostics.js", "/diagnostics.wasm"]) {
    const reply = await fetch(origin + path, {signal:AbortSignal.timeout(10000)});
    assert.equal(reply.status, 200);
    const bytes = Buffer.from(await reply.arrayBuffer());
    assert(bytes.length > 0);
    if (path.endsWith(".wasm")) assert(bytes.subarray(0, 4).equals(Buffer.from([0, 97, 115, 109])));
  }
  for (const path of ["/check", "/en/install", "/repair"]) {
    const denied = await fetch(origin + path, {method:"POST", body:"", signal:AbortSignal.timeout(10000)});
    assert.equal(denied.status, 405, path);
  }
  router.mark("read-only Rescue verified over HTTP");
  if (standalone) {
    router.send("\x03");
    await router.expect(/## Application terminated/);
    await router.stop();
  }
}
