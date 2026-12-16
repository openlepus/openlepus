import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { dnsCommand } from "./controller.mjs";
import { ACK, client, openDhcp, RELEASE, REQUEST } from "./dhcp-client.mjs";
import { A, AAAA, answer, query, rr } from "./dns-wire.mjs";
import { boot, nativeDhcp, servicesProfile } from "./router-lab.mjs";

// Wait for evidence from the replacement process, independent of any
// dashboard or the previous worker's last successful health check.
async function replaceWorker(router, role) {
  const status = () => dnsCommand(router, role + "-status");
  const before = (await status()).lan;
  assert(Number(before) > 1);
  await dnsCommand(router, "stop-lan-" + role);
  const until = performance.now() + 30000;
  while (performance.now() < until) {
    const current = (await status()).lan;
    if (current !== before && Number(current) > 1) return;
    await delay(150);
  }
  assert.fail(role + " worker was not replaced");
}

test(servicesProfile + " reconciles wired DHCP names in the local DNS zone", {
  skip:!["dns", "native"].includes(servicesProfile), timeout:120000,
}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-dns-names-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {radios:0});
  await router.expect(/^routing ready wan=eth1 lan=eth0$/);
  const server = Buffer.from([10,42,0,1]);
  const link = await openDhcp(t, dir + "/lan", {
    mac:Buffer.from("525400000201","hex"), server, router:server, dns:server,
    first:Buffer.from([10,42,0,100]), last:Buffer.from([10,42,0,150]),
    mask:Buffer.from([255,255,255,0]), leaseSeconds:3600, durable:true, reference:!nativeDhcp,
  });
  // A separate wired peer can still query after a RELEASE or lease expiry.
  const reader = client(20);
  const {address:source} = await link.bind(reader, {hostname:"Reader"});
  async function expect(name, result, {type = A, previous, timeout = 5000} = {}) {
    const start = performance.now();
    for (;;) {
      const request = query(name, type);
      const response = await link.dns(reader, source, request);
      // A delayed packet from another attempt must never satisfy a retry.
      assert.deepEqual(response.subarray(0,2), request.subarray(0,2));
      assert.deepEqual(response.subarray(12,request.length), request.subarray(12));
      const expected = answer(request, {
        aa:true, code:result === undefined ? 3 : 0, record:result ? rr(A, result, 0) : [],
      });
      const elapsed = performance.now() - start;
      if (response.equals(expected)) return elapsed;
      if (elapsed >= timeout || (result === undefined && !previous)) {
        assert.deepEqual(response, expected, name);
      }
      // Only the exact preceding local answer can race reconciliation.
      assert.deepEqual(response, answer(request, {
        aa:true, code:previous ? 0 : 3, record:previous ? rr(A, previous, 0) : [],
      }));
      await delay(60);
    }
  }
  async function removed(name, previous, timeout) {
    await expect(name, undefined, {previous, timeout});
    // A transient withdrawal of the entire snapshot during a file change
    // cannot prove the individual name was actually removed.
    await expect("reader.lan.test", source);
    await expect(name);
  }
  function release(peer, ciaddr) {
    link.send(peer, RELEASE, {ciaddr, selected:server, unicast:true});
    link.forget(ciaddr);
  }
  async function rename(peer, ciaddr, hostname) {
    const request = link.send(peer, REQUEST, {ciaddr, hostname, unicast:true});
    assert.deepEqual(await link.reply(request, ACK), ciaddr);
  }

  const desk = "dEsK.lan.test";
  await expect("reader.lan.test", source);
  await expect(desk);
  const first = client(1);
  const {address} = await link.bind(first, {hostname:"Desk"});
  const elapsed = await expect(desk, address);
  t.diagnostic("first lookup after ACK and ARP reached A in " + elapsed.toFixed(1) + " ms");
  await expect("desk.lan.test", null, {type:AAAA});
  let old = desk;
  for (const name of ["New-Desk", "Desk", "Repeat-1", "Repeat-2", "Desk", "New-Desk"]) {
    await rename(first, address, name);
    const current = name + ".lan.test";
    await expect(current, address);
    await expect(old);
    old = current;
  }
  for (const role of ["dns", "dhcp"]) {
    await replaceWorker(router, role);
    await expect("new-desk.lan.test", address);
    await expect(desk);
  }
  const second = client(2);
  const rival = await link.bind(second, {hostname:nativeDhcp ? "NEW-DESK.lan.test." : "NEW-DESK"});
  assert.notDeepEqual(rival.address, address);
  if (nativeDhcp) {
    await removed("new-desk.lan.test", address);
    await rename(second, rival.address, "Printer.LAN.TEST.");
    await expect("printer.lan.test", rival.address);
    await expect("new-desk.lan.test", address);
    for (const invalid of ["printer_name", "printer.other.test", "printer.sub.lan.test"]) {
      await rename(second, rival.address, invalid);
      await removed("printer.lan.test", rival.address);
      await expect(invalid.includes(".") ? invalid : invalid + ".lan.test");
      await rename(second, rival.address, "Printer");
      await expect("printer.lan.test", rival.address);
    }
    await rename(second, rival.address, "origin.test");
    await removed("printer.lan.test", rival.address);
    await expect("origin.test", Buffer.from([192,0,2,1]));
    await rename(second, rival.address, "rescue.test");
    await expect("rescue.test");
  } else {
    // The pinned dnsmasq publishes only the last claimant. A separate
    // renewal fences the transition from the first address to the second.
    await rename(reader, source, "Reader-2");
    await expect("reader-2.lan.test", source);
    await expect("new-desk.lan.test", rival.address);
    // It also removes the domain before publishing a hostname. A former
    // owner has to renew before its name reappears in the lease file.
    await rename(second, rival.address, "Foreign.elsewhere.test");
    await expect("foreign.lan.test", rival.address);
    await expect("foreign.elsewhere.test");
    await expect("new-desk.lan.test");
    await rename(first, address, "New-Desk");
    await expect("new-desk.lan.test", address);
    await rename(reader, source, "Reader");
    await expect("reader.lan.test", source);
  }
  release(second, rival.address);
  if (!nativeDhcp) await removed("foreign.lan.test", rival.address);
  release(first, address);
  await removed("new-desk.lan.test", address);
  const next = client(3);
  const lease = await link.bind(next, {hostname:"Desk", requested:address, seconds:8});
  assert.deepEqual(lease.address, address);
  await expect(desk, address);
  await expect("new-desk.lan.test");
  if (nativeDhcp) {
    link.forget(address);
    await removed(desk, address, 16000);
  } else {
    // The pinned dnsmasq grants a minimum of two minutes.
    release(next, address);
    await removed(desk, address);
  }
});
