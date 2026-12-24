import { connect } from "node:net";
import assert from "node:assert/strict";
import { ownGuest, withGuestDirectory } from "../service-layouts/lab/guest-process.mjs";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { buildPath } from "../service-layouts/lab/artifacts.mjs";
export function counters(line) {
  return Object.fromEntries(Array.from(line.matchAll(/(\w+)=(\d+)/g),
    ([, key, value]) => [key, Number(value)]));
}
export async function runFirmware(t, name, exercise) {
  const firmware = process.env.OPENLEPUS_RESCUE_FIRMWARE || process.env.OPENLEPUS_EFI;
  assert(firmware, "Set OPENLEPUS_RESCUE_FIRMWARE to external ARM64 UEFI firmware");
  return withGuestDirectory("probe", dir => exerciseFirmware(t, dir, firmware, name, exercise));
}

async function exerciseFirmware(t, dir, firmware, name, exercise) {
  const args = ["-machine", "virt,acpi=off", "-cpu", "cortex-a57", "-accel", "tcg", "-m", "512",
    "-nodefaults", "-no-user-config", "-display", "none", "-serial", "stdio", "-monitor", "none",
    "-no-reboot", "-bios", firmware, "-kernel", buildPath(name + ".efi"), "-device", "virtio-rng-device",
    "-qmp", "unix:" + dir + "/qmp,server=on,wait=off",
    "-netdev", "stream,id=lan,server=on,addr.type=unix,addr.path=" + dir + "/lan",
    "-device", "virtio-net-device,netdev=lan,mac=52:54:00:00:03:01"];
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
    const media = () => verifyMedia(dir + "/qmp", 0);
    const read = await media();
    assert.equal(read, 0);
    const result = await exercise(dir, samples);
    assert.equal(await media(), 0);
    return result;
  } catch (error) {
    t.diagnostic(log);
    throw error;
  } finally {
    await stop();
  }
}

async function verifyMedia(path, count) {
  const socket = connect(path);
  socket.setTimeout(5000, () => socket.destroy(new Error("QMP timeout")));
  try {
    const lines = createInterface({input:socket})[Symbol.asyncIterator]();
    assert(JSON.parse((await lines.next()).value).QMP);
    async function query(execute) {
      socket.write(JSON.stringify({execute})+"\n");
      for (;;) {
        const response = JSON.parse((await lines.next()).value);
        if (!response.event) return response.return;
      }
    }
    await query("qmp_capabilities");
    const devices = await query("query-block");
    assert.equal(devices.length,count);
    for (const device of devices) assert.equal(device.inserted.ro,true);
    if (!count) assert.deepEqual(await query("query-named-block-nodes"),[]);
    const stats = await query("query-blockstats");
    return stats.reduce((sum, device) => sum + device.stats.rd_bytes, 0);
  } finally { socket.destroy(); }
}
