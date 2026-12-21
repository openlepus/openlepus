import assert from "node:assert/strict";
import {execFileSync, spawnSync} from "node:child_process";
import {link, mkdir, mkdtemp, rm, symlink, writeFile} from "node:fs/promises";
import path from "node:path";
import test from "node:test";
import {checkCommandEntries} from "./command-archive.mjs";
import {auditBusybox, readNewc} from "./image-busybox-audit.mjs";

async function fixture(t) {
  const dir = await mkdtemp("/tmp/openlepus-image-audit-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  await mkdir(path.join(dir, "bin"));
  await mkdir(path.join(dir, "sbin"));
  return dir;
}

function archive(dir, names) {
  return execFileSync("cpio", ["--create", "--format=newc", "--quiet"], {
    cwd:dir, input:names.join("\n") + "\n",
  });
}

// gen_init_cpio includes a NUL in symlink data, unlike GNU cpio.
function newcEntry(name, mode, data, ino, nlink = 1) {
  const filename = Buffer.from(name + "\0");
  const fields = [ino, mode, 0, 0, nlink, 0, data.length, 0, 0, 0, 0, filename.length, 0];
  const header = Buffer.from("070701" + fields.map(n => n.toString(16).padStart(8, "0")).join(""));
  const pad = bytes => Buffer.alloc((4 - bytes.length % 4) % 4);
  const prefix = Buffer.concat([header, filename]);
  return Buffer.concat([prefix, pad(prefix), data, pad(data)]);
}

test("a clean image permits unrelated ELF strings and native shell links", async t => {
  const dir = await fixture(t);
  await writeFile(path.join(dir, "bin/lepus"), Buffer.concat([
    Buffer.from([0x7f, 0x45, 0x4c, 0x46]), Buffer.from("an unavailable /bin/busybox path"),
  ]), {mode:0o755});
  await link(path.join(dir, "bin/lepus"), path.join(dir, "bin/lsh"));
  await writeFile(path.join(dir, "sbin/helper"), "#!/bin/lsh\nstatus\n", {mode:0o755});
  const image = archive(dir, ["bin", "sbin", "bin/lepus", "bin/lsh", "sbin/helper"]);
  assert.deepEqual(auditBusybox(image), []);
});

test("detect BusyBox, hard and symbolic links and dependent scripts", async t => {
  const dir = await fixture(t);
  await writeFile(path.join(dir, "bin/busybox"), Buffer.concat([
    Buffer.from([0x7f, 0x45, 0x4c, 0x46]), Buffer.from("BusyBox v1.37.0"),
  ]), {mode:0o755});
  await link(path.join(dir, "bin/busybox"), path.join(dir, "bin/uptime"));
  await symlink("busybox", path.join(dir, "bin/sh"));
  await symlink("sh", path.join(dir, "bin/login"));
  await writeFile(path.join(dir, "sbin/helper"), "#!/bin/login\nstatus\n", {mode:0o755});
  await writeFile(path.join(dir, "sbin/other"), "#!/bin/other\nexec /bin/busybox ip link\n", {mode:0o755});
  const image = archive(dir, ["bin", "sbin", "bin/busybox", "bin/uptime", "bin/sh", "bin/login", "sbin/helper", "sbin/other"]);
  const entries = readNewc(image);
  assert.equal(entries.get("/bin/busybox").inode, entries.get("/bin/uptime").inode);
  const result = auditBusybox(image);
  const has = (name, reason) => result.some(item => item.name === name && item.reason === reason);
  assert(has("/bin/busybox", "busybox-named entry"));
  assert(result.some(item => item.reason === "busybox ELF signature"));
  assert(has("/bin/uptime", "hard link to busybox"));
  assert(has("/bin/sh", "link to busybox"));
  assert(has("/bin/login", "link to busybox"));
  assert(has("/sbin/helper", "script depends on busybox"));
  assert(has("/sbin/other", "script depends on busybox"));
  assert(has("/sbin/other", "script interpreter absent"));
  const imagePath = path.join(dir, "image.cpio");
  await writeFile(imagePath, image);
  const command = spawnSync(process.execPath, ["tests/e2e/image-busybox-audit.mjs", imagePath], {encoding:"utf8"});
  assert.equal(command.status, 1, command.stderr);
  assert.deepEqual(JSON.parse(command.stdout), result);
});

test("report a missing conventional shell even without a BusyBox file", async t => {
  const dir = await fixture(t);
  await writeFile(path.join(dir, "sbin/helper"), "#!/bin/sh\nstatus\n", {mode:0o755});
  const result = auditBusybox(archive(dir, ["sbin", "sbin/helper"]));
  assert(result.some(item => item.reason === "script interpreter absent"));
  assert(result.some(item => item.reason === "script requires a shell"));
});

test("detect shells selected by env options", async t => {
  const dir = await fixture(t);
  await writeFile(path.join(dir, "sbin/helper"), "#!/usr/bin/env -S sh -e\nstatus\n", {mode:0o755});
  const result = auditBusybox(archive(dir, ["sbin", "sbin/helper"]));
  assert(result.some(item => item.reason === "script requires a shell"));
  assert(result.some(item => item.reason === "script interpreter absent"));
});

test("identify a renamed standalone BusyBox without inventing a hard link", async t => {
  const dir = await fixture(t);
  await writeFile(path.join(dir, "bin/utility"), Buffer.concat([
    Buffer.from([0x7f, 0x45, 0x4c, 0x46]), Buffer.from("BusyBox v1.37.0"),
  ]), {mode:0o755});
  const result = auditBusybox(archive(dir, ["bin", "bin/utility"]));
  assert.deepEqual(result, [{name:"/bin/utility", reason:"busybox ELF signature"}]);
});

test("detect gen_init_cpio NUL-terminated symlink targets", () => {
  const image = Buffer.concat([
    newcEntry("bin/login", 0o120777, Buffer.from("busybox\0"), 1),
    newcEntry("TRAILER!!!", 0, Buffer.alloc(0), 2),
  ]);
  assert(auditBusybox(image).some(item => item.name === "/bin/login" && item.reason === "link to busybox"));
  const malformed = Buffer.concat([
    newcEntry("bin/login", 0o120777, Buffer.from("busy\0box\0"), 1),
    newcEntry("TRAILER!!!", 0, Buffer.alloc(0), 2),
  ]);
  assert.throws(() => auditBusybox(malformed), /invalid symlink target/);
});

test("reject malformed, truncated and appended archives", async t => {
  const dir = await fixture(t);
  await writeFile(path.join(dir, "bin/lepus"), "native", {mode:0o755});
  const image = archive(dir, ["bin", "bin/lepus"]);
  assert.throws(() => readNewc(Buffer.from("not an archive")));
  assert.throws(() => readNewc(image.subarray(0, 112)));
  assert.throws(() => readNewc(Buffer.concat([image, image])));
});

test("reject symlink cycles instead of reporting a clean image", async t => {
  const dir = await fixture(t);
  await symlink("two", path.join(dir, "bin/one"));
  await symlink("one", path.join(dir, "bin/two"));
  assert.throws(() => auditBusybox(archive(dir, ["bin", "bin/one", "bin/two"])), /invalid symlink chain/);
});

test("command archives require exact paths, independent PID 1 and a single payload per group", () => {
  const empty = Buffer.alloc(0), shared = Buffer.from("commands"), init = Buffer.from("init");
  const paths = ["/sbin/lepus", "/bin/ps"];
  function check({name = "bin/ps", ino = 1, count = 2, payload = shared, extra = [],
                  boot = 2, first = empty, mode = 0o100755} = {}) {
    const image = Buffer.concat([
      newcEntry("sbin/lepus", 0o100755, first, 1, count),
      newcEntry(name, mode, payload, ino, count),
      newcEntry("init", 0o100755, init, boot, 2),
      newcEntry("sbin/init", 0o100755, empty, boot, 2),
      newcEntry("sbin/nft", 0o100755, Buffer.from("nft"), 3),
      ...extra,
      newcEntry("TRAILER!!!", 0, empty, 4),
    ]);
    checkCommandEntries(readNewc(image), paths, shared, init, false);
  }
  check();
  assert.throws(() => check({name:"sbin/ps"}), /command paths/);
  assert.throws(() => check({ino:5}), /sbin\/lepus/);
  assert.throws(() => check({boot:1}), /sbin\/lepus/);
  assert.throws(() => check({count:3}), /sbin\/lepus/);
  assert.throws(() => check({mode:0o120777}), /bin\/ps/);
  assert.throws(() => check({payload:init}), /wrong executable/);
  assert.throws(() => check({first:shared}), /sbin\/lepus/);
  assert.throws(() => check({extra:[newcEntry("usr/bin/lab", 0o100755, shared, 5)]}), /command paths/);
  assert.throws(() => check({extra:[newcEntry("other", 0o100755, empty, 1, 2)]}), /sbin\/lepus/);
});
