import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { connect } from "node:net";
import { createInterface } from "node:readline";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { bootWatchdog } from "./watchdog-r3.mjs";
import { r3Macs } from "./bpi-r3.mjs";
import { ACK, REQUEST, client, openDhcp } from "./dhcp-client.mjs";
import { leaseLookups } from "./dns-wire.mjs";
import { initialWired } from "./wired-settings.mjs";

// Read the MT7986 TOPRGU registers independently of Linux. Only the modeled
// timer may request a reset. QMP never pauses or restarts the guest.
async function checkWatchdog(dir, recovered) {
  const socket = connect(dir + "/qmp");
  socket.setTimeout(5000, () => socket.destroy(new Error("QMP timeout")));
  try {
    const lines = createInterface({input:socket})[Symbol.asyncIterator]();
    assert(JSON.parse((await lines.next()).value).QMP);
    async function query(execute, args) {
      socket.write(JSON.stringify({execute, arguments:args}) + "\n");
      for (;;) {
        const reply = JSON.parse((await lines.next()).value);
        if (reply.event) continue;
        assert(!reply.error, reply.error?.desc);
        return reply.return;
      }
    }
    await query("qmp_capabilities");
    const text = await query("human-monitor-command", {"command-line":"xp /4wx 0x1001c000"});
    const words = text.split("1001c000:")[1]?.trim().split(/\s+/);
    assert.equal(words?.length, 4, "expected four TOPRGU registers");
    const [mode, length, , status] = words.map(Number);
    assert.equal(mode & 0x49, 1, "watchdog enabled without IRQ or dual stage");
    assert.equal(length >> 5, 30 * 64, "30 seconds in 512-tick units at 32768 Hz");
    assert.equal(status >>> 30, recovered ? 2 : 0, "bit 31 hardware, bit 30 software reset");
  } finally { socket.destroy(); }
}

test("BPI-R3 watchdog recovers stalled supervision and a blocked PID 1", {timeout:480000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-r3-watchdog-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = await bootWatchdog(t, dir);
  await checkWatchdog(dir, false);

  const [, mac] = await r3Macs(dir + "/sd.img");
  const ip = text => Buffer.from(text.split(".").map(Number));
  const server = ip(initialWired.lan);
  const scope = {
    mac, server, mask:ip("255.255.255.0"),
    first:ip(initialWired.first), last:ip(initialWired.last), leaseSeconds:3600,
    router:server, dns:server, durable:true, upstream:ip(initialWired.resolver),
  };
  const peer = client(10, 255), hostname = "Desk", name = "desk.lan.test";
  const first = await openDhcp(t, dir + "/lan", scope);
  const {address} = await first.bind(peer, {hostname});
  await leaseLookups(first, peer, address).expect(name, address);
  await first.disconnect();

  // Check the persisted name before DHCP can register it again. Each fresh
  // connection needs a distinct transaction ID to avoid replaying an ACK.
  let xid = 0x57445400;
  async function checkLan() {
    const lan = await openDhcp(t, dir + "/lan", scope);
    await lan.resolve(peer, address);
    await leaseLookups(lan, peer, address).expect(name, address);
    const request = lan.send(peer, REQUEST, {requested:address, flag:true, hostname, xid:++xid});
    assert.deepEqual(await lan.reply(request, ACK), address);
    await lan.disconnect();
  }

  // No WAN, browser or LAN traffic for longer than the watchdog period.
  await delay(35000);
  await checkLan();
  for (const fault of ["supervisor", "init"]) {
    router.mark("inject " + fault);
    router.inject(fault);
    if (fault === "supervisor") {
      await router.expect(/watchdog lab: supervisor stalled/, 15000);
      await router.expect(/init: watchdog supervision stalled/, 25000);
    } else {
      await router.expect(/watchdog lab: PID 1 blocked/, 15000);
    }
    await router.expect(/mtk-toprgu: watchdog timeout, resetting system/, 60000);
    router.mark("hardware reset");
    await router.ready();
    await checkWatchdog(dir, true);
    await checkLan();
    router.mark(fault + " DNS and DHCP restored");
  }
  // A first answer alone could hide a reboot loop.
  await delay(35000);
  await checkLan();
  await router.stop();
});
