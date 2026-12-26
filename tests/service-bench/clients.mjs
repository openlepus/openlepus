// Drive each profile in a fresh Node process. router-lab reads the profile
// at module load, before constructing the QEMU command and worker overlays.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { buildPath } from "../service-layouts/lab/artifacts.mjs";
import { artifact, manifest, sha } from "../service-layouts/lab/public-archive.mjs";
import { overlays, profiles, workerName } from "./profiles.mjs";
import { clientChecks } from "./client-metrics.mjs";

process.umask(0o077);
const [label, order = "ABCDEBCDEACDEAB", samples = "20", mode] = process.argv.slice(2);
const count = Number(samples);
assert(label && /^[a-zA-Z0-9_-]+$/.test(label), "supply a fresh result name");
assert(/^[ABCDE]{1,20}$/.test(order), "use one to twenty profiles A–E");
assert(mode === undefined || (mode === "overload" && /^[BDE]+$/.test(order)),
  "overload compares split, dns and native");
assert(Number.isInteger(count) && count >= 2 && count <= 20);
assert(!process.env.OPENLEPUS_EFI && !process.env.OPENLEPUS_DIRECT_EFI);
const directory = "tests/service-bench/_build/clients";
const results = directory + "/" + label;
mkdirSync(directory, {recursive:true});
mkdirSync(results);

function save(name, value) {
  writeFileSync(results + "/" + name + ".json", JSON.stringify(value, null, 2) + "\n", {flag:"wx"});
}

// Stop commands exist only in the lab. Compare one uninstrumented admin
// root throughout this pass, separately from the wired controller pass.
// Its identity and digest stay private. Record only public build inputs.
const read = path => readFileSync(buildPath(path));
const base = "admin/router.cpio";
const kernel = "kernel/out/arch/arm64/boot/Image";
const selected = [...order].map(letter => profiles[letter]);
const workers = [...new Set(selected.flatMap(overlays))];
const inputDigests = new Map([base, "admin/root.sqfs", kernel, ...workers.map(w => w + ".cpio")]
  .map(path => [path, sha(read(path))]));
if (mode) inputDigests.set("lab.sqfs",sha(read("lab.sqfs")));
const archives = {};
for (const worker of workers) {
  const cpio = read(worker + ".cpio");
  const name = workerName(worker);
  const elf = read("aarch64/" + name);
  const expected = {path:"usr/sbin/" + name, mode:"100755", uid:0, gid:0, ...artifact(elf)};
  assert.deepEqual(manifest(cpio), [expected], "unexpected client worker overlay");
  archives[worker] = {elf:expected, cpio:artifact(cpio)};
}
save("metadata", {
  order, count, mode, cpus:1, cpu:"cortex-a57", ramMiB:256, machine:"virt,accel=tcg",
  root:base, kernel:artifact(read(kernel)), workers:archives,
  profiles:Object.fromEntries(selected.map(profile => [profile, overlays(profile)])),
});

const captures = [], failures = [];
for (const [index, profile] of selected.entries()) {
  const id = String(index + 1).padStart(2,"0") + "-" + profile;
  const result = spawnSync("moon", ["run", "tools/e2e.mbtx", "--", "bench-client"], {
    env:{
      ...process.env,
      OPENLEPUS_SERVICES:profile, OPENLEPUS_CLIENT_COUNT:String(count),
      OPENLEPUS_CLIENT_LOAD:mode??"",
      OPENLEPUS_CLIENT_CAPTURE:label + "/" + id, OPENLEPUS_TEST_MODE:"full", LAB_TRACE:"",
    },
    encoding:"utf8",
  });
  for (const [path, digest] of inputDigests) {
    assert(sha(read(path)) === digest, "benchmark input changed during " + id + " at " + path);
  }
  if (result.error) throw result.error;
  if (result.status !== 0) {
    failures.push(id);
    console.error(id, result.stderr, result.stdout);
    continue;
  }
  const row = JSON.parse(readFileSync(results + "/" + id + ".json", "utf8"));
  assert.equal(row.profile, profile);
  assert.equal(row.latencyUs.length, count);
  captures.push(row);
  console.log(id, count, "clients, burst successful/error/timeout",
    row.burst.ok, row.burst.error, row.burst.timeout, "occupied offer", row.claim.occupiedOffered);
}

// Pool individual microsecond samples. A partial run still records the
// completed boots and failures, but cannot produce comparison percentiles.
const summary = {};
for (const profile of new Set(selected)) {
  const boots = captures.filter(row => row.profile === profile);
  const rows = boots.flatMap(boot => boot.latencyUs);
  const metrics = {};
  const expected = selected.filter(name => name === profile).length;
  const evidence = clientChecks(boots,expected,mode);
  if (!failures.length && evidence.measurementComplete && boots.length >= 3 && count >= 20) {
    for (const key of Object.keys(rows[0])) {
      const times = rows.map(row => row[key]).sort((a,b) => a-b);
      assert(times.every(n => Number.isSafeInteger(n) && n >= 0));
      const rank = p => times[Math.ceil(times.length * p) - 1];
      metrics[key] = {n:times.length, p50_us:rank(.5), p95_us:rank(.95)};
    }
  }
  summary[profile] = {boots:boots.length, samples:rows.length, metrics, ...evidence};
  console.log(profile, "measurement complete", evidence.measurementComplete, "checks", evidence.checks);
}
const measurementComplete = Object.values(summary).every(row => row.measurementComplete);
save("summary", {failures, measurementComplete, profiles:summary});
if (!measurementComplete) process.exitCode = 1;
