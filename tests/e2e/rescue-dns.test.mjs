import assert from "node:assert/strict";
import test from "node:test";
import { client, openDhcp } from "./dhcp-client.mjs";
import { A, AAAA, TXT, answer, opt, query, rr, word } from "./dns-wire.mjs";
import { checkRescueDnsRuntime, runFirmware, sizes } from "./rescue-guest.mjs";
import { boot } from "./router-lab.mjs";

const ip = last => Buffer.from([10,0,2,last]);
const scope = {
  server:ip(15), dns:ip(15), first:ip(32), last:ip(35), spare:ip(36),
  mac:Buffer.from("525400000301", "hex"), mask:Buffer.from([255,255,255,0]),
  leaseSeconds:60, reference:false, timeout:2000,
};

function padded(bytes) {
  const length = bytes - query("rescue.test", A, opt(1232)).length - 4;
  const extra = [...opt(1232).slice(0,-2), ...word(length + 4), 0,12, ...word(length), ...Buffer.alloc(length)];
  const q = query("rescue.test", A, extra);
  assert.equal(q.length, bytes);
  return q;
}

test("isolated firmware DNS answers only for the recovery link", {timeout:60000}, async t => {
  const base = await sizes(t, "rescue-dhcp");
  const active = await sizes(t, "rescue-dhcp-dns");
  for (const key of Object.keys(base)) {
    assert(active[key] - base[key] <= (key === "loaded" ? 64 : 48) * 1024, key);
  }
  await runFirmware(t, "rescue-dhcp-dns", null, async (dir, samples) => {
    const lan = await openDhcp(t, dir + "/lan", scope);
    const peer = client(1);
    const {address} = await lan.bind(peer);
    const record = rr(A, ip(15), 0);
    let worst = 0;
    async function exchange(q, expected) {
      const start = performance.now();
      const data = await lan.dns(peer, address, q);
      worst = Math.max(worst, performance.now() - start);
      assert.deepEqual(data, expected);
    }
    for (const [q, reply] of [
      [query("ReScUe.TeSt"), {record}],
      [query("rescue.test", AAAA), {}],
      [query("rescue.test", TXT), {}],
      [query("test"), {}],
      [query("missing.test"), {code:3}],
      [query("ready.openlepus.test", TXT), {code:3}],
      [query("outside.example"), {aa:false, code:5}],
      [query("rescue.test", A, opt(1232, 1)), {aa:false, extra:opt(1232, 0, 1)}],
      [padded(1232), {record, extra:opt(1232)}],
    ]) await exchange(q, answer(q, {aa:true, ra:false, ...reply}));

    const two = Buffer.concat([query("rescue.test"), query("test", AAAA).subarray(12)]);
    two.writeUInt16BE(2, 4);
    await exchange(two, Buffer.from([two[0],two[1],0x81,1, 0,0,0,0,0,0,0,0]));
    for (const packet of [padded(1233), Buffer.alloc(11), answer(query("rescue.test"))]) {
      lan.sendDns(peer, address, packet);
    }
    await lan.quiet();
    const last = query("rescue.test");
    await exchange(last, answer(last, {aa:true, ra:false, record}));
    assert(worst < 2000);
    t.diagnostic("Lease " + address.join(".") + ", DNS " + scope.server.join(".") +
      ", maximum UDP round trip " + worst.toFixed(1) + " ms");
    assert.equal(samples.length, 0);
  });
});

test("two TCP clients release their slots after a partial frame and an idle connection", {timeout:60000}, async t => {
  await sizes(t, "rescue-dhcp-dns-metrics");
  await runFirmware(t, "rescue-dhcp-dns-metrics", "damaged", async (dir, samples) => {
    const vm = boot(t, dir, "rescue-client", [["lan","03:02"]], undefined,
      {radios:0, rescueMode:"dns", dnsProbe:true});
    try {
      const [result] = await vm.expect(/^wr (?:dns transport ready|failed.*)$/);
      assert.equal(result, "wr dns transport ready");
    } finally {
      await vm.stop();
    }
    const end = await checkRescueDnsRuntime(t, samples);
    assert.equal(end.dns_udp, 1);
    assert.equal(end.dns_tcp, 5);
    assert.equal(end.dns_full, 1);
    assert.equal(end.dns_expired, 2);
    assert.equal(end.dns_peak, 2);
    // The first sample has no lease. Compare against the same binding
    // while the firmware is waiting for the two existing peers to expire.
    const occupied = samples.findLast(s => s.dns_active > 0 && s.dns_tcp === 3 && s.dns_udp === 1);
    assert(occupied, "missing occupied slot sample");
    assert.equal(end.heap_live, occupied.heap_live);
  });
});
