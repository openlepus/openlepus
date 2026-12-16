import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { createInterface } from "node:readline";
import { test } from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { buildPath } from "./artifacts.mjs";
import { disk, verifyMedia } from "./rescue-media.mjs";
import { boot } from "./router-lab.mjs";

// Only one point-to-point stream. Neither endpoint has a user network.
const profile = process.env.OPENLEPUS_PROBE_TARGET;
assert(["linux", "rescue", "direct", "recovery"].includes(profile));

async function client(t, dir, peer, {restart, media}) {
  const vm = boot(t, dir, "probe-client", [["lan", "03:02"]], undefined, {radios:0, probePeer:peer});
  try {
    await sample(t, vm, peer, media);
    if (restart) {
      await restart();
      vm.send("restart");
      await sample(t, vm, peer, media);
    }
  } finally {
    await vm.stop();
  }
}

async function sample(t, vm, peer, media) {
  const [idle] = await vm.expect(/^probe (?:idle |failed).*/);
  t.diagnostic(idle);
  assert(idle.startsWith("probe idle peer=" + peer + " "));
  const warm = counters(idle);
  if (media) {
    const [observed] = await vm.expect(/^probe (?:media=|failed).*/);
    assert.equal(observed, "probe media=" + media);
  }
  const [load] = await vm.expect(/^probe (?:load |failed).*/);
  t.diagnostic(load);
  assert(load.startsWith("probe load peer=" + peer + " runs=26 "));
  const obs = counters(load);
  if (peer !== "control") {
    for (const result of [warm, obs]) {
      assert(result.ack_ms < 2000 && result.timer_ms >= 175 && result.timer_ms < 2000);
    }
  } else {
    assert.equal(warm.ack_ms + warm.timer_ms + obs.ack_ms + obs.timer_ms, 0);
  }
  if (peer !== "linux") {
    assert(obs.http_ms < 3000 && obs.first_ms < 3000);
    assert(obs.heartbeat_ms >= 4000 && obs.heartbeat_ms < 10000);
  }
  const [result] = await vm.expect(/^probe (?:pass|failed).*/);
  assert.equal(result, "probe pass peer=" + peer);
}

function counters(line) {
  return Object.fromEntries(Array.from(line.matchAll(/(\w+)=(\d+)/g),
    ([, key, value]) => [key, Number(value)]));
}

// Inspect the PE actually embedded in each U-Boot binary, including the two
// instrumented variants. The on-disk file size excludes zero-filled sections.
async function sizes(t, name) {
  const efi = await readFile(buildPath(name + ".efi"));
  const image = await readFile(buildPath(name + ".bin"));
  assert(image.includes(efi), name + " embeds its matching EFI application");
  const pe = efi.readUInt32LE(60);
  assert.equal(efi.readUInt32LE(pe), 0x4550);
  assert.equal(efi.readUInt16LE(pe + 4), 0xaa64);
  const header = pe + 24;
  assert.equal(efi.readUInt16LE(header), 0x20b);
  assert.equal(efi.readUInt16LE(header + 68), 10); // EFI application
  assert(efi.readUInt32LE(header + 108) >= 2);
  assert.equal(efi.readBigUInt64LE(header + 120), 0n, "no PE imports");
  const result = {efi:efi.length, uboot:image.length, loaded:efi.readUInt32LE(header + 56)};
  t.diagnostic(name + " bytes " + JSON.stringify(result));
  return result;
}

async function runFirmware(t, name, damaged, probe, measured) {
  const dir = await mkdtemp("/tmp/openlepus-probe-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const args = ["-machine", "virt,acpi=off", "-cpu", "cortex-a57", "-accel", "tcg", "-m", "512",
    "-nodefaults", "-no-user-config", "-display", "none", "-serial", "stdio", "-monitor", "none",
    "-no-reboot", "-bios", buildPath(name + ".bin"), "-device", "virtio-rng-device",
    "-qmp", "unix:" + dir + "/qmp,server=on,wait=off",
    "-netdev", "stream,id=lan,server=on,addr.type=unix,addr.path=" + dir + "/lan",
    "-device", "virtio-net-device,netdev=lan,mac=52:54:00:00:03:01"];
  if (damaged) {
    await disk(dir + "/disk", "damaged");
    args.push("-drive", "if=none,id=bad,file=" + dir + "/disk,format=raw,readonly=on",
      "-device", "virtio-blk-device,drive=bad");
  }
  const vm = spawn("qemu-system-aarch64", args, {stdio:["ignore","pipe","inherit"]});
  const closed = once(vm, "close");
  const samples = [];
  let log = "";
  createInterface({input:vm.stdout}).on("line", line => {
    log += line + "\n";
    if (line.includes("RESCUE_METRICS ")) samples.push(counters(line));
  });
  const listening = "SNP + lwIP listening 10.0.2.15:80";
  try {
    for (let i = 0; i < 300 && vm.exitCode === null && !log.includes(listening); i++) await delay(100);
    assert.match(log, /booting embedded Rescue EFI/);
    assert(log.includes(listening), log);
    const media = () => verifyMedia(dir + "/qmp", Number(damaged));
    const read = await media();
    assert(read < 1024 * 1024 && (damaged ? read > 0 : read === 0));
    await client(t, dir, probe ? "rescue" : "control", {media:damaged ? "damaged" : "missing"});
    await media();
    if (!measured) {
      assert.equal(samples.length, 0);
      return;
    }
    // Wait for a fresh sample after the client has disappeared.
    const count = samples.length;
    for (let i = 0; i < 60 && samples.length === count; i++) await delay(100);
    assert(samples.length > count && count > 1, "firmware pump stalled");
    const [initial] = samples;
    const end = samples.at(-1);
    t.diagnostic(name + " idle " + JSON.stringify(initial));
    t.diagnostic(name + " " + JSON.stringify(end));
    assert.equal(initial.ms, 0);
    assert.equal(initial.requests + initial.timers, 0);
    assert(end.ms >= 10000);
    assert.equal(end.errors + end.alloc_errors, 0);
    assert.equal(end.udp_peak, Number(probe));
    assert.equal(end.udp_used, Number(probe));
    assert.equal(end.requests, probe ? 28 : 0);
    assert.equal(end.timers, end.requests);
    assert.equal(end.heap_live, initial.heap_live, "no retained request or stream");
    assert(end.heap_peak > 0 && end.heap_peak <= 65536);
    assert(end.lwip_peak > 0 && end.lwip_peak <= 65536);
    assert(end.tcp_peak > 0 && end.tcp_peak <= 24);
    return end;
  } finally {
    vm.kill("SIGKILL");
    await closed;
  }
}

if (profile === "linux") {
  test("shared service on an isolated Linux worker", {timeout:90000}, async t => {
    const dir = await mkdtemp("/tmp/openlepus-probe-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    const server = boot(t, dir, "probe-server", [["lan", "03:01"]], undefined, {radios:0});
    await server.expect(/^probe server ready$/);
    await client(t, dir, "linux", {restart:async () => {
      server.send("restart");
      await server.expect(/^init: reaped pid=/);
      await server.expect(/^probe server ready$/);
    }});
  });
} else {
  test("shared service before Linux boot in " + profile, {timeout:240000}, async t => {
    const base = await sizes(t, profile);
    const probe = await sizes(t, profile + "-probe");
    for (const key of Object.keys(base)) assert(probe[key] - base[key] <= 4096, key);
    await sizes(t, profile + "-metrics");
    await sizes(t, profile + "-probe-metrics");
    // Cold boot each variant. Check both default and opt-in behavior
    // against the same HTTP workload, with missing and damaged media.
    await runFirmware(t, profile, false, false, false);
    await runFirmware(t, profile + "-probe", false, true, false);
    const control = await runFirmware(t, profile + "-metrics", true, false, true);
    const active = await runFirmware(t, profile + "-probe-metrics", true, true, true);
    assert(active.heap_peak - control.heap_peak <= 256, "tracked heap growth");
  });
}
