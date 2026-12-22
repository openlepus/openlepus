import assert from "node:assert/strict";
import { statSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { once } from "node:events";
import { lstat, mkdtemp, open, readFile, readdir, rm, writeFile } from "node:fs/promises";
import { get } from "node:https";
import test from "node:test";
import { connect, checkServerIdentity } from "node:tls";
import { gunzipSync } from "node:zlib";
import { buildPath } from "./artifacts.mjs";
import { bootR3, cardFor } from "./bpi-r3.mjs";
import { checkDevicePrograms } from "./device-archive.mjs";
import { readNewc } from "./image-busybox-audit.mjs";
import { loopbackPort } from "./loopback.mjs";

async function cold(t, dir) {
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port});
  try {
    const [, id, pin] = router.identity;
    // Obtain the public certificate without sending an HTTP request.
    // Only the fingerprint from the independent console can authorize it.
    const socket = connect({host:"127.0.0.1", port, rejectUnauthorized:false,
      signal:AbortSignal.timeout(15000)});
    let cert;
    try {
      await once(socket, "secureConnect");
      cert = socket.getPeerX509Certificate();
      assert.equal(cert.fingerprint256.replaceAll(":", "").toLowerCase(), pin);
      assert.equal(cert.subject, "CN=OpenLepus Wired " + id);
      assert(cert.verify(cert.publicKey));
    } finally {
      socket.destroy();
    }
    const response = await new Promise((resolve, reject) => {
      const req = get({host:"127.0.0.1", port, agent:false, ca:cert.toString(),
        checkServerIdentity:(_, leaf) => checkServerIdentity("10.42.0.1", leaf),
        signal:AbortSignal.timeout(15000)}, resolve);
      req.on("error", reject);
    });
    assert.equal(response.socket.getPeerX509Certificate().fingerprint256, cert.fingerprint256);
    assert.equal(response.statusCode, 200);
    assert.equal(response.headers["www-authenticate"], undefined);
    let body = "";
    for await (const chunk of response) body += chunk;
    assert.match(body, /OpenLepus/);
    return {id, pin, publicKey:cert.publicKey.export({format:"der", type:"spki"})};
  } finally {
    await router.stop();
  }
}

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
        const [, inode, mode, , , name] = row.split("/");
        assert(inode && mode && name !== undefined, "invalid debugfs listing");
        return {inode, mode, name};
      }).filter(({inode, name}) => inode !== "0" && name !== "." && name !== "..");
  }
  return {file, first, inspect, entries};
}

function checkFreshState(dir, disk) {
  const {inspect, entries} = extractState(dir, disk);
  const root = entries("/");
  assert(root.length === 2 && root.some(row => row.name === "identity" && row.mode === "100600") &&
    root.some(row => row.name === "lost+found" && row.mode === "040700"), "unexpected TF state");
  assert.equal(entries("/lost+found").length, 0);
  assert(inspect("cat /identity").equals(Buffer.from("OpenLepus TF fresh v1\n")), "expected fresh marker");
}

test("unbooted TF template contains production programs and fresh state", async t => {
  const dir = await mkdtemp("/tmp/openlepus-tf-audit-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
  assert.deepEqual(await readdir(buildPath("device-tf-local")), ["boot.cpio"]);
  const archive = await readFile(buildPath("device-tf-local/boot.cpio"));
  const files = readNewc(archive);
  for (const [name, entry] of files) {
    assert(!/setup\.html|admin\.users|serial-rescue/.test(name));
    assert(!entry.data.toString("ascii", 0, 80).includes("-----BEGIN "));
  }
  for (const suffix of ["crt", "key"]) {
    const entry = files.get("/etc/admin." + suffix);
    assert.equal(entry.mode & 0o170000, 0o120000);
    assert.equal(entry.data.toString().replace(/\0$/, ""), "/run/device/server." + suffix);
  }
  await checkDevicePrograms(dir, archive, "board-init", {tf:true});
  const disk = buildPath("bpi-r3/tf-local-disk/sd.img");
  assert((await lstat(disk)).isFile(), "expected a regular TF image");
  checkFreshState(dir, disk);
  // Compare the raw card's actual U-Boot ramdisk with the audited archive.
  const input = await open(disk, "r");
  try {
    const offset = 128 * 1024 * 1024;
    const header = Buffer.alloc(64);
    assert.equal((await input.read(header, 0, 64, offset)).bytesRead, 64);
    assert.equal(header.readUInt32BE(), 0x27051956);
    assert.equal(header.readUInt32BE(28), 0x05160301);
    const size = header.readUInt32BE(12);
    assert(size > 0 && size <= offset - header.length);
    const payload = Buffer.alloc(size);
    assert.equal((await input.read(payload, 0, size, offset + header.length)).bytesRead, size);
    assert(gunzipSync(payload, {maxOutputLength:archive.length}).equals(archive),
      "TF card and audited archive differ");
  } finally {
    await input.close();
  }
});

test("fresh TF cards initialize independently and retain their offline HTTPS identity", {timeout:300000}, async t => {
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
  const a = await mkdtemp("/tmp/openlepus-id-");
  t.after(() => rm(a, {recursive:true, force:true}));
  const b = await mkdtemp("/tmp/openlepus-id-");
  t.after(() => rm(b, {recursive:true, force:true}));
  const first = await cold(t, a);
  assert.deepEqual(await cold(t, a), first);
  const other = await cold(t, b);
  assert.notEqual(first.id, other.id);
  assert.notEqual(first.pin, other.pin);
  assert(!first.publicKey.equals(other.publicKey));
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
  seed("reset.tmp");
  seed("dhcp-radio.v1.initialized");
  seed("dhcp-radio.v1.keep");
  install();
  const identity = await cold(t, dir);
  recoverJournal();
  assert(has("dhcp-radio.v1.initialized"), "staged intent erased a lease marker");
  if (has("reset.tmp")) debug("rm /reset.tmp");
  assert(!has("reset.tmp"));
  seed("reset");
  // Wired settings are already gone. Radio lease records remain.
  assert(!has("settings"));
  seed("dhcp-radio.v1.tmp");
  seed("dhcp-radio.v1");
  install();
  assert.deepEqual(await cold(t, dir), identity);
  recoverJournal();
  for (const name of ["reset", "dhcp-radio.v1", "dhcp-radio.v1.tmp", "dhcp-radio.v1.initialized"]) {
    assert(!has(name), "reset left " + name);
  }
  assert(inspect("cat /dhcp-radio.v1.keep").equals(Buffer.from("yes")), "unrelated file changed");
});
