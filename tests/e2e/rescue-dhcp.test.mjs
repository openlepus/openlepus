import assert from "node:assert/strict";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { checkDhcp, checkOccupied } from "./dhcp-cases.mjs";
import { client, openDhcp } from "./dhcp-client.mjs";
import { checkRescueBrowser, checkRescueScan } from "./rescue-browser.mjs";
import { runFirmware, sizes } from "./rescue-guest.mjs";

const ip = last => Buffer.from([10,0,2,last]);
const scope = {
  server:ip(15), first:ip(32), last:ip(35), spare:ip(36),
  mac:Buffer.from("525400000301", "hex"), mask:Buffer.from([255,255,255,0]),
  leaseSeconds:60, reference:false, timeout:2000,
};

async function checkRuntime(t, samples) {
  const count = samples.length;
  for (let i = 0; i < 50 && samples.length === count; i++) await delay(100);
  assert(count && samples.length > count, "firmware pump stalled");
  const end = samples.at(-1);
  t.diagnostic("idle " + JSON.stringify(samples[0]) + " loaded " + JSON.stringify(end));
  assert.equal(end.errors + end.alloc_errors, 0);
  assert.equal(end.udp_peak, 0);
  assert(end.heap_peak > 0 && end.heap_peak <= 65536);
  assert(end.lwip_peak > 0 && end.lwip_peak <= 65536);
  assert(end.tcp_peak <= 24);
}

test("browser access over a lease and explicit fixed-address fallback", {timeout:180000}, async t => {
  for (const [name, mode, medium] of [
    ["rescue-metrics","static",null],
    ["rescue-dhcp","dhcp",null],
    ["rescue-dhcp-metrics","dhcp","damaged"],
  ]) {
    await runFirmware(t, name, medium, async (dir, samples) => {
      await checkRescueBrowser(t, dir, {mode, media:medium ?? "missing"});
      if (name.endsWith("-metrics")) await checkRuntime(t, samples);
    });
  }
});

test("a disconnected peer retains its lease and a full pool permits static access", {timeout:90000}, async t => {
  await runFirmware(t, "rescue-dhcp-metrics", null, async (dir, samples) => {
    await t.test("occupy four addresses and disconnect without RELEASE", async peer => {
      const link = await openDhcp(peer, dir + "/lan", scope);
      const addresses = new Set();
      for (let i = 0; i < 4; i++) {
        const lease = await link.bind(client(i+1));
        addresses.add(lease.address.readUInt32BE());
      }
      assert.equal(addresses.size, 4);
    });
    await checkRescueBrowser(t, dir, {mode:"static", media:"missing"});
    await checkRuntime(t, samples);
  });
});

test("avoid an occupied address and keep Web Rescue reachable after exhaustion", {timeout:90000}, async t => {
  await runFirmware(t, "rescue-dhcp-metrics", null, async (dir, samples) => {
    await t.test("an active peer has no lease", async peer => {
      await checkOccupied(peer, dir + "/lan", scope);
    });
    await checkRescueBrowser(t, dir, {mode:"static", media:"missing"});
    await checkRuntime(t, samples);
  });
});

test("a renewal completes while Web Rescue scans a read-only disk", {timeout:60000}, async t => {
  await runFirmware(t, "rescue-dhcp-metrics", "blank", async (dir, samples) => {
    await checkRescueScan(t, dir);
    await checkRuntime(t, samples);
  });
});

test("isolated pre-boot DHCP image and lease behavior across cold boots", {timeout:120000}, async t => {
  const base = await sizes(t, "rescue");
  const active = await sizes(t, "rescue-dhcp");
  for (const key of Object.keys(base)) {
    assert(active[key] - base[key] <= (key === "loaded" ? 40 : 32) * 1024, key);
  }
  for (const damaged of [false, true]) {
    const name = damaged ? "rescue-dhcp-metrics" : "rescue-dhcp";
    if (damaged) await sizes(t, name);
    await runFirmware(t, name, damaged ? "damaged" : null, async (dir, samples) => {
      await checkDhcp(t, dir + "/lan", scope);
      if (damaged) await checkRuntime(t, samples);
      else assert.equal(samples.length, 0);
    });
  }
});
