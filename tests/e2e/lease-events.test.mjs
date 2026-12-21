import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { ACK, client, DISCOVER, OFFER, openDhcp, RELEASE, REQUEST, shareLan } from "./dhcp-client.mjs";
import { leaseLookups } from "./dns-wire.mjs";
import { boot, connectLab, nativeDhcp, networkOnReload, secondAdmin, servicesProfile } from "./router-lab.mjs";

// Arm before REQUEST or RELEASE. The timer ends when the first matching DOM
// mutation reaches the host, including the browser automation round trip.
async function observe(page, mac, present) {
  await page.evaluate(({mac, present}) => {
    const list = document.getElementById("leases");
    const find = () => [...list.children].find(item => item.children[2]?.textContent === mac);
    if (Boolean(find()) === present) throw new Error("unexpected initial lease");
    window.nextLease = new Promise(resolve => {
      const observer = new MutationObserver(() => {
        const row = find();
        if (Boolean(row) !== present) return;
        clearTimeout(timer);
        observer.disconnect();
        resolve(present ? [row.children[0].textContent, row.children[1].textContent] : true);
      });
      const timer = setTimeout(() => { observer.disconnect(); resolve(false); }, 8000);
      observer.observe(list, {subtree:true, childList:true, characterData:true});
    });
  }, {mac, present});
}

test("LAN lease events update live dashboards and survive a manager restart", {timeout:120000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-lease-feed-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["switch","02:01"]]);
  await router.expect(/^init: ready pid=1$/);
  const peer = client(42);
  const disconnect = await shareLan(router, dir, peer.mac);
  const {client:forwarder, translated, page} = await connectLab(t, dir, router);
  const server = Buffer.from([10,42,0,1]);
  const scope = {
    stopping:router.stopping,
    mac:Buffer.from("525400000201", "hex"), server, mask:Buffer.from([255,255,255,0]),
    first:Buffer.from([10,42,0,100]), last:Buffer.from([10,42,0,150]),
    router:server, dns:server, leaseSeconds:3600, durable:true, reference:!nativeDhcp,
  };
  const mac = peer.mac.toString("hex").match(/../g).join(":");
  let link = await openDhcp(t, dir + "/peer", scope);
  const draft = "10.42.0.116";
  await page.locator("#set-first").evaluate((input, draft) => { input.value = draft; }, draft);
  const rounds = Number(process.env.OPENLEPUS_LEASE_SAMPLES || 1);
  assert(Number.isInteger(rounds) && rounds >= 1 && rounds <= 30);
  const pages = [page];
  let previous;
  for (const readers of [1, 2]) {
    if (readers === 2) pages.push(await secondAdmin(page));
    const view = pages.at(-1);
    for (let n = 0; n < rounds; n++) {
      const hostname = "peer-" + readers + "-" + n;
      const discover = link.send(peer, DISCOVER, {flag:true, hostname});
      const requested = await link.reply(discover, OFFER);
      await observe(view, mac, true);
      const request = link.send(peer, REQUEST, {...discover, requested, selected:server});
      const [visible, lease] = await Promise.all([
        view.evaluate(() => window.nextLease).then(row => ({row, at:performance.now()})),
        link.reply(request, ACK).then(async address => {
          const ack = performance.now();
          if (servicesProfile !== "native") return {address, ack};
          // Count ARP and every lookup attempt from the same verified ACK.
          await link.resolve(peer, address);
          const {expect} = leaseLookups(link, peer, address);
          await expect(hostname + ".lan.test", address);
          const dns = performance.now();
          // Once the returning client's new name resolves, the old one must be gone.
          if (previous) await expect(previous + ".lan.test");
          previous = hostname;
          return {address, ack, dns};
        }),
      ]);
      const {address, ack, dns} = lease;
      assert.deepEqual(visible.row, [hostname, address.join(".")], "first lease row after REQUEST");
      const added = visible.at - request.sentAt;
      // Independent host observations can arrive in either order.
      if (dns !== undefined) t.diagnostic("readers=" + readers + " ACK→DNS=" +
        (dns - ack).toFixed(1) + " ms ACK→DOM=" + (visible.at - ack).toFixed(1) + " ms");
      if (readers === 2 && n === rounds - 1) {
        // Disconnect without releasing. A valid lease remains visible,
        // including after the manager reconstructs it on a new connection.
        await page.locator("#leases").filter({hasText:mac}).waitFor();
        disconnect();
        const stale = page.locator("#status[data-state=stale]").waitFor();
        router.send("restart");
        await stale;
        await router.expect(/^init: started pid=/);
        await page.locator("#status[data-state=fresh]").waitFor();
        const net = await networkOnReload(view);
        const restored = net.leases.filter(row => row.mac === mac);
        assert.deepEqual(restored.map(row => [row.name, row.address]), [visible.row]);
        if (nativeDhcp) {
          assert.equal(net.dhcp.storage, "Ready");
          assert.equal(net.dhcp.pool.bound, 2);
          assert.equal(net.dhcp.pool.available, 49);
        } else {
          assert.equal(net.dhcp ?? null, null);
        }
        assert.equal(await page.locator("#set-first").inputValue(), draft);
        await forwarder.live(translated);
        link = await openDhcp(t, dir + "/peer", scope);
      }
      await observe(view, mac, false);
      const release = link.send(peer, RELEASE, {ciaddr:address, selected:server, unicast:true});
      link.forget(address);
      assert(await view.evaluate(() => window.nextLease), "released lease did not disappear");
      const removed = performance.now() - release.sentAt;
      t.diagnostic(servicesProfile + " readers=" + readers + " REQUEST→DOM=" + added.toFixed(1) +
        " ms RELEASE→DOM=" + removed.toFixed(1) + " ms");
      for (const p of pages) await p.locator("#lease-count").filter({hasText:/^1$/}).waitFor();
    }
  }
  if (nativeDhcp) {
    // No release and no further responses from this peer. The worker
    // expires the lease on its own timer while both dashboards stay open.
    await link.bind(peer, {seconds:8});
    disconnect();
    for (const p of pages) await p.locator("#leases").filter({hasText:mac}).waitFor();
    for (const p of pages) {
      await p.locator("#lease-count").filter({hasText:/^1$/}).waitFor({timeout:15000});
      assert(!(await p.locator("#leases").textContent()).includes(mac));
      await p.locator("#dhcp-pool").filter({hasText:/50 of 51 available|可用 50 \/ 51/}).waitFor();
    }
  }
  await forwarder.live(translated);
});
