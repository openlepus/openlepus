import assert from "node:assert/strict";
import {access} from "node:fs/promises";
import test from "node:test";
import {linuxFixture} from "./linux-fixture.mjs";
import {upstreamDhcp} from "./dhcp-upstream.mjs";

for (const scenario of ["broadcast", "unicast", "rebind"]) test(`native DHCP client handles ${scenario} on an isolated ARM64 link`, {timeout:45000}, async t => {
  const unicast = scenario !== "broadcast", rebind = scenario === "rebind";
  const {peer, output} = await linuxFixture(t, {
    name:"dhcpclient", marker:"DHCP CLIENT: PASS",
    append:"OPENLEPUS_DHCP_FIXTURE=1" + (rebind ? " OPENLEPUS_DHCP_REBIND=1" : ""),
    network:dir => [
      "-netdev", unicast ? `stream,id=isolated,server=on,addr.type=unix,addr.path=${dir}/wan` : "user,id=isolated,restrict=on",
      "-device", "virtio-net-device,netdev=isolated,mac=52:54:00:12:34:56",
    ],
    async connect(dir, vm) {
      if (!unicast) return;
      for (let i=0; i<500; i++) {
        if (!vm.pid || vm.exitCode !== null || vm.signalCode) return;
        try { await access(dir + "/wan"); break; }
        catch (error) { if (error.code !== "ENOENT" || i === 499) throw error; }
        await new Promise(resolve => setTimeout(resolve, 10));
      }
      return upstreamDhcp(t, dir + "/wan", {unicast:true, echo:rebind, rebind});
    },
  });
  if (unicast) {
    assert.equal(peer.acks, rebind ? 3 : 1, `independent upstream received REQUESTs\n${output}`);
    if (rebind) {
      assert.match(output, /DHCP CLIENT: WALL JUMP/, output);
      assert(peer.renewals > 0, `independent upstream ignored unicast renewal\n${output}`);
      assert(peer.rebindings > 0, `independent upstream received broadcast rebinding\n${output}`);
      assert.equal(peer.replacementRenewals, 1, "replacement must accept the next unicast renewal");
      assert.match(output, /DHCP CLIENT: REBOUND/, output);
    }
  }
});
