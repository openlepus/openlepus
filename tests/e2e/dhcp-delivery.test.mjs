import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { ACK, INFORM, NAK, REQUEST, client, openDhcp } from "./dhcp-client.mjs";
import { boot, nativeDhcp } from "./router-lab.mjs";

const server = Buffer.from([10,42,0,1]);
const scope = {
  mac:Buffer.from("525400000201","hex"), server, mask:Buffer.from([255,255,255,0]),
  first:Buffer.from([10,42,0,100]), last:Buffer.from([10,42,0,150]),
  leaseSeconds:3600, router:server, dns:server, durable:true,
};
const counts = /^dhcp counts received=(\d+) recv_error=(\d+) unavailable=(\d+) suppressed=(\d+) send_failed=(\d+) sent=(\d+)$/;

// Keep the ordinary lease-recovery and fallback clients uninstrumented.
// No ARP warm-up, retries, extra wait for service readiness or longer
// packet deadlines. Read the idle counters only after client verification.
test("observe first DISCOVER and cold INIT-REBOOT delivery independently", {
  skip:!nativeDhcp, timeout:120000,
}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-delivery-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const peer = client(1,255);
  let address;
  for (const returning of [false,true]) {
    const name = returning ? "INIT-REBOOT" : "DISCOVER";
    for (const path of ["wan","lan"]) await rm(dir + "/" + path, {force:true});
    const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {
      radios:0, reuseState:returning, dhcpCounts:true,
      onLine(line) {
        if (counts.test(line)) t.diagnostic(name + " " + line);
      },
    });
    await router.expect(/^routing ready wan=eth1 lan=eth0$/);
    const link = await openDhcp(t, dir + "/lan", scope);
    if (returning) {
      const request = link.send(peer, REQUEST, {requested:address, flag:true});
      assert.deepEqual(await link.reply(request, ACK), address);
      await link.resolve(peer, address);
    } else {
      ({address} = await link.bind(peer));
      const renew = link.send(peer, REQUEST, {ciaddr:address, unicast:true});
      assert.deepEqual(await link.reply(renew, ACK), address);
      await link.reply(link.send(peer, INFORM, {ciaddr:address, unicast:true}), ACK);
      await link.reply(link.send(client(2), REQUEST, {requested:Buffer.from([10,43,0,100])}), NAK);
    }
    const total = returning ? 1 : 5;
    const report = await router.expect(new RegExp("^dhcp counts received=" + total + " .*$"), 10000);
    assert.deepEqual(report[0].match(counts).slice(1).map(Number), [total,0,0,0,0,total]);
    await link.quiet();
    await router.stop();
  }
});
