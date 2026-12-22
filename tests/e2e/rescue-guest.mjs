import assert from "node:assert/strict";
import { ownGuest, withGuestDirectory } from "./guest-process.mjs";
import { readFile } from "node:fs/promises";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { buildPath } from "./artifacts.mjs";
import { disk, verifyMedia } from "./rescue-media.mjs";

export function counters(line) {
  return Object.fromEntries(Array.from(line.matchAll(/(\w+)=(\d+)/g),
    ([, key, value]) => [key, Number(value)]));
}

// Call only after the ARM64 client has disconnected. Require a fresh
// sample from the firmware pump and allow idle DNS sessions to drain.
export async function checkRescueDnsRuntime(t, samples) {
  const count = samples.length;
  for (let i = 0; i < 50 && (samples.length === count || samples.at(-1).dns_active); i++) {
    await delay(100);
  }
  assert(count > 0 && samples.length > count, "firmware stopped reporting after peer exit");
  const end = samples.at(-1);
  t.diagnostic("DNS after peer exit " + JSON.stringify(end));
  assert(end.ms > samples[count-1].ms, "stale firmware sample");
  assert(end.dns_udp > 0);
  assert.equal(end.dns_active, 0);
  assert.equal(end.udp_used, 1);
  assert.equal(end.udp_peak, 1);
  assert.equal(end.errors + end.alloc_errors, 0);
  assert(end.heap_peak > 0 && end.heap_peak <= 65536);
  assert(end.lwip_peak > 0 && end.lwip_peak <= 65536);
  assert(end.tcp_peak > 0 && end.tcp_peak <= 24);
  return end;
}

// Inspect the standalone PE, including instrumented service profiles.
// The on-disk file size excludes zero-filled sections.
export async function sizes(t, name) {
  const efi = await readFile(buildPath(name + ".efi"));
  const pe = efi.readUInt32LE(60);
  assert.equal(efi.readUInt32LE(pe), 0x4550);
  assert.equal(efi.readUInt16LE(pe + 4), 0xaa64);
  const header = pe + 24;
  assert.equal(efi.readUInt16LE(header), 0x20b);
  assert.equal(efi.readUInt16LE(header + 68), 10); // EFI application
  assert(efi.readUInt32LE(header + 108) >= 2);
  assert.equal(efi.readBigUInt64LE(header + 120), 0n, "no PE imports");
  const result = {efi:efi.length, loaded:efi.readUInt32LE(header + 56)};
  t.diagnostic(name + " bytes " + JSON.stringify(result));
  return result;
}

export async function runFirmware(t, name, medium, exercise) {
  const firmware = process.env.OPENLEPUS_RESCUE_FIRMWARE || process.env.OPENLEPUS_EFI;
  assert(firmware, "Set OPENLEPUS_RESCUE_FIRMWARE to external ARM64 UEFI firmware");
  return withGuestDirectory("probe", dir => exerciseFirmware(t, dir, firmware, name, medium, exercise));
}

async function exerciseFirmware(t, dir, firmware, name, medium, exercise) {
  const args = ["-machine", "virt,acpi=off", "-cpu", "cortex-a57", "-accel", "tcg", "-m", "512",
    "-nodefaults", "-no-user-config", "-display", "none", "-serial", "stdio", "-monitor", "none",
    "-no-reboot", "-bios", firmware, "-kernel", buildPath(name + ".efi"), "-device", "virtio-rng-device",
    "-qmp", "unix:" + dir + "/qmp,server=on,wait=off",
    "-netdev", "stream,id=lan,server=on,addr.type=unix,addr.path=" + dir + "/lan",
    "-device", "virtio-net-device,netdev=lan,mac=52:54:00:00:03:01"];
  if (medium) {
    const image = medium.stateImage ?? dir + "/disk";
    if (!medium.stateImage) await disk(image, medium);
    // Keep the 145 MiB scan in flight across a DHCP retransmission even
    // when the host serves the entire sparse image from memory.
    const limit = medium === "blank" ? ",throttling.bps-read=" + 32 * 1024 * 1024 : "";
    args.push("-drive", "if=none,id=bad,file=" + image + ",format=raw,readonly=on" + limit,
      "-device", "virtio-blk-device,drive=bad");
  }
  const {vm, stop, finish} = ownGuest(t, args);
  const samples = [];
  let log = "";
  const serial = createInterface({input:vm.stdout});
  serial.on("line", line => {
    log = (log + line + "\n").slice(-65536);
    if (line.includes("RESCUE_METRICS ")) samples.push(counters(line));
  });
  const listening = "SNP + lwIP listening 10.0.2.15:80";
  try {
    for (let i = 0; i < 300 && !log.includes(listening); i++) {
      if (serial.closed || !vm.pid || vm.exitCode !== null || vm.signalCode) {
        await stop();
        await finish();
        assert.fail("firmware serial closed during startup");
      }
      await delay(100);
    }
    assert.match(log, /SNP initialized/);
    assert(log.includes(listening), log);
    const media = () => verifyMedia(dir + "/qmp", medium ? 1 : 0);
    const read = await media();
    assert(read < 1024 * 1024 && (medium ? read > 0 : read === 0));
    const result = await exercise(dir, samples);
    const total = await media();
    if (medium === "blank") assert(total >= 145 * 1024 * 1024, "full scan");
    return result;
  } catch (error) {
    t.diagnostic(log);
    throw error;
  } finally {
    await stop();
  }
}
