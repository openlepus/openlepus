import assert from "node:assert/strict";
import { statSync } from "node:fs";
import { execFileSync, spawnSync } from "node:child_process";
import { lstat, mkdtemp, open, readFile, readdir, rm, writeFile } from "node:fs/promises";
import test from "node:test";
import { checkRawTf, checkFreshExt4 } from "./bpi-r3-disk.mjs";
import { buildPath } from "./artifacts.mjs";
import { cardFor, coldTf } from "./bpi-r3.mjs";
import { checkCommandArchive } from "./command-archive.mjs";
import { checkDevicePrograms, checkTfContents } from "./device-archive.mjs";

// Extract p8 without mounting the image or logging its contents.
function extractState(dir, disk) {
  const info = execFileSync("sgdisk", ["-i", "8", disk],
    {encoding:"utf8", env:{...process.env, LC_ALL:"C"}});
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

function checkFreshState(dir, disk) {
  const {inspect, entries, file} = extractState(dir, disk);
  checkFreshExt4(file);
  const root = entries("/");
  assert(root.length === 2 && root.some(row => row.name === "identity" && row.mode === "100600") &&
    root.some(row => row.name === "lost+found" && row.mode === "040700"), "unexpected TF state");
  assert(root.every(row => row.uid === "0" && row.gid === "0"), "expected root-owned TF state");
  assert.equal(entries("/lost+found").length, 0);
  assert(inspect("cat /identity").equals(Buffer.from("OpenLepus TF fresh v1\n")), "expected fresh marker");
}

test("unbooted TF inventory rejects undeclared data and substituted resources", async () => {
  const archive = await readFile(buildPath("device-tf-local/boot.cpio"));
  const {entries, accounted} = await checkCommandArchive(archive, "production", "board-init");
  async function reject(name, change, error) {
    const altered = new Map(entries);
    altered.set(name, {...entries.get(name), ...change});
    await assert.rejects(checkTfContents({entries:altered, accounted}), error);
  }
  await reject("/state/settings.bak", {...entries.get("/etc/group"), data:Buffer.from("backup")},
    /unexpected TF archive entries/);
  await reject("/etc/admin.key", {data:Buffer.from("/state/server.key\0")}, /wrong TF payload/);
  await reject("/etc/tf-local", {mode:0o040755}, /wrong TF mode/);
  await reject("/dev/console", {rdevMinor:2}, /wrong TF console/);
  await reject("/sbin/lepus", {uid:1000}, /unexpected TF archive owner/);
  await reject("/www/tf-en.html", {data:entries.get("/www/tf-zh-CN.html").data}, /wrong TF payload/);
  const data = Buffer.from(entries.get("/www/web.wasm").data);
  data.write("-----BEGIN PRIVATE KEY-----", 128);
  await reject("/www/web.wasm", {data}, /unexpected PEM/);
});

test("unbooted TF rejects deferred inode table initialization", async t => {
  const dir = await mkdtemp("/tmp/openlepus-tf-itable-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const file = dir + "/lazy.ext4";
  // A discard that returns zeroes can mark the tables initialized even in lazy mode.
  execFileSync("mkfs.ext4", ["-q", "-E", "nodiscard,lazy_itable_init=1", file, "32M"],
    {stdio:"pipe"});
  assert.throws(() => checkFreshExt4(file), /expected initialized TF inode tables/);
});

test("unbooted TF rejects hidden data outside the application archive", async t => {
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
  const dir = await mkdtemp("/tmp/openlepus-tf-residue-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const disk = await cardFor(dir);
  const archive = await readFile(buildPath("device-tf-local/boot.cpio"));
  const {file} = extractState(dir, disk);
  const debug = command => execFileSync("debugfs", ["-R", command, file],
    {encoding:"utf8", env:{...process.env, LC_ALL:"C"}, stdio:"pipe"});
  const free = Number(debug("ffb").match(/Free blocks found:\s+(\d+)/)?.[1]);
  const size = Number(debug("stats").match(/^Block size:\s+(\d+)$/m)?.[1]);
  assert(free > 0 && size >= 1024 && (free+1)*size <= statSync(file).size);
  async function mark(path, offset) {
    const copy = await open(path, "r+");
    try {
      await copy.write(Buffer.from([0xa5]), 0, 1, offset);
    } finally {
      await copy.close();
    }
  }
  await mark(file, free*size);
  assert.throws(() => checkFreshExt4(file), /unexpected data in free TF state blocks/);
  await mark(disk, 12*1024**2);
  await assert.rejects(checkRawTf(disk, archive), /unexpected TF data in gap/);
  await mark(disk, 4*1024**2+0x40000+8192);
  await assert.rejects(checkRawTf(disk, archive), /unexpected TF secondary environment/);
});

test("unbooted TF template contains production programs and fresh state", async t => {
  const dir = await mkdtemp("/tmp/openlepus-tf-audit-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
  assert.deepEqual(await readdir(buildPath("device-tf-local")), ["boot.cpio"]);
  const archive = await readFile(buildPath("device-tf-local/boot.cpio"));
  await checkDevicePrograms(dir, archive, "board-init", {tf:true});
  const disk = buildPath("bpi-r3/tf-local-disk/sd.img");
  assert((await lstat(disk)).isFile(), "expected a regular TF image");
  checkFreshState(dir, disk);
  await checkRawTf(disk, archive);
});

// Supply synthetic cold markers around real guest identities. QEMU cannot
// establish a physical power cycle or a separate peer's cable placement.
async function checkOfflinePair(dir, first, second, other) {
  async function record(name, {id, pin, pem}) {
    const env = "Loading Environment from MMC... Reading from MMC(0)... OK";
    const lines = [
      "F0: 102B 0000", "F5: 0000 0000", "NOTICE: BL2: v2.13.0 (mt7986-sdmmc-ddr4)",
      "NOTICE: WDT: Cold boot", "U-Boot 2025.10", env, env,
      ...[131072, 262144, 524288].map(block =>
        "MMC read: dev # 0, block # " + block + ", count 46 ... 46 blocks read: OK"),
      "Starting kernel ...", "init: ready pid=1", "Wired device " + id + " certificate SHA256 " + pin,
      "BPI-R3 microSD state and switch ports ready", "https ready", "routing ready wan=wan lan=lan0",
      "private sample " + name,
    ];
    await writeFile(dir + "/" + name, lines.join("\r\n"));
    await writeFile(dir + "/" + name + ".pem", pem);
  }
  await record("first", first);
  await record("second", second);
  await record("other", other);
  const run = (name, cert = name) => {
    const result = spawnSync(process.execPath, ["tests/e2e/bpi-r3-wired.mjs", "raw",
      dir + "/first", dir + "/first.pem", dir + "/" + name, dir + "/" + cert + ".pem"],
      {encoding:"utf8", timeout:10000});
    assert.equal(result.error, undefined);
    const text = result.stdout + result.stderr;
    for (const value of [dir, first.id, other.id, first.pin, other.pin, "private sample", "BEGIN CERTIFICATE"]) {
      assert(!text.includes(value), "private trace data in output");
    }
    return result.status;
  };
  assert.equal(run("second"), 0);
  assert.equal(run("first"), 1);
  assert.equal(run("other"), 1);
  assert.equal(run("second", "other"), 1);
  await record("wrong-id", {...second, id:other.id});
  assert.equal(run("wrong-id"), 1);
  await writeFile(dir + "/second.pem", Buffer.alloc(16385));
  assert.equal(run("second"), 1);
  await writeFile(dir + "/second.pem", second.pem + first.pem);
  assert.equal(run("second"), 1);
}

test("fresh TF cards initialize independently and retain their offline HTTPS identity", {timeout:300000}, async t => {
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
  const a = await mkdtemp("/tmp/openlepus-id-");
  t.after(() => rm(a, {recursive:true, force:true}));
  const b = await mkdtemp("/tmp/openlepus-id-");
  t.after(() => rm(b, {recursive:true, force:true}));
  const first = await coldTf(t, a);
  const second = await coldTf(t, a);
  assert(first.pem === second.pem, "identity changed after restart");
  const other = await coldTf(t, b);
  assert(first.id !== other.id && first.pin !== other.pin, "shared fresh identity");
  assert(!first.publicKey.equals(other.publicKey));
  await checkOfflinePair(a, first, second, other);
});

// Inject durable directory states on an offline private copy. This models
// interrupted cleanup, without assuming where a physical power cut lands.
test("TF reset requires committed intent and resumes partial cleanup", {timeout:240000}, async t => {
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
  const dir = await mkdtemp("/tmp/openlepus-reset-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const disk = await cardFor(dir);
  const {file, first, inspect, entries} = extractState(dir, disk);
  const debug = request => execFileSync("debugfs", ["-w", "-R", request, file],
    {cwd:dir, stdio:"pipe"});
  const has = name => entries("/").some(row => row.name === name);
  function seed(name) {
    assert(!has(name), "unexpected existing " + name);
    debug("write sample /" + name);
    assert(inspect("cat /" + name).equals(Buffer.from("yes")), "failed to seed " + name);
  }
  function install() {
    execFileSync("dd", ["if=" + file, "of=" + disk, "bs=512", "seek=" + first,
      "count=65536", "conv=notrunc", "status=none"]);
  }
  function recoverJournal() {
    extractState(dir, disk);
    execFileSync("e2fsck", ["-E", "journal_only", "-y", file], {stdio:"pipe"});
  }
  await writeFile(dir + "/sample", "yes");
  seed("identity.tmp"); // A partial first write must not supersede the fresh marker.
  seed("reset.tmp");
  seed("dhcp-radio.v1.initialized");
  seed("dhcp-radio.v1.keep");
  install();
  const identity = await coldTf(t, dir);
  recoverJournal();
  assert(!has("identity.tmp"), "stale identity staging record survived initialization");
  assert(has("dhcp-radio.v1.initialized"), "staged intent erased a lease marker");
  if (has("reset.tmp")) debug("rm /reset.tmp");
  assert(!has("reset.tmp"));
  seed("reset");
  // Wired settings are already gone. Radio lease records remain.
  assert(!has("settings"));
  seed("dhcp-radio.v1.tmp");
  seed("dhcp-radio.v1");
  install();
  assert((await coldTf(t, dir)).pem === identity.pem, "identity changed after reset");
  recoverJournal();
  for (const name of ["reset", "dhcp-radio.v1", "dhcp-radio.v1.tmp", "dhcp-radio.v1.initialized"]) {
    assert(!has(name), "reset left " + name);
  }
  assert(inspect("cat /dhcp-radio.v1.keep").equals(Buffer.from("yes")), "unrelated file changed");
});
