import assert from "node:assert/strict";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { createConnection, createServer } from "node:net";
import test from "node:test";
import { ACK, client, DISCOVER, OFFER, openDhcp, RELEASE, REQUEST } from "./dhcp-client.mjs";
import { boot, connectLab, nativeDhcp, networkOnReload, secondAdmin, servicesProfile } from "./router-lab.mjs";

// Share the router's isolated Unix stream between the forwarding guest
// and a second DHCP client. Never interleave partial Ethernet frames.
function frames(socket, send) {
  let tail = Buffer.alloc(0);
  socket.on("data", chunk => {
    tail = Buffer.concat([tail, chunk]);
    while (tail.length >= 4) {
      const n = tail.readUInt32BE();
      assert(n >= 14 && n <= 65535);
      if (tail.length < 4 + n) break;
      send(tail.subarray(0, 4 + n));
      tail = tail.subarray(4 + n);
    }
  });
}

async function shareLan(t, dir, peerMac) {
  const router = createConnection(dir + "/switch");
  const peers = new Map();
  t.after(() => {
    for (const peer of peers.keys()) peer.destroy();
    router.destroy();
  });
  await once(router, "connect");
  for (const name of ["lan", "peer"]) {
    const server = createServer(peer => {
      peers.set(peer, name === "peer" ? peerMac : Buffer.from("525400000202","hex"));
      peer.once("close", () => peers.delete(peer));
      frames(peer, frame => router.write(frame));
    }).listen(dir + "/" + name);
    t.after(() => server.close());
    await once(server, "listening");
  }
  frames(router, frame => {
    for (const [peer, mac] of peers) {
      if ((frame[4] & 1) || frame.subarray(4, 10).equals(mac)) peer.write(frame);
    }
  });
  return () => {
    const entry = [...peers].find(([, mac]) => mac.equals(peerMac));
    assert(entry, "test client was not attached");
    peers.delete(entry[0]);
    entry[0].destroy();
  };
}

// Arm before REQUEST or RELEASE. The timer ends when the first matching DOM
// mutation reaches the host, including the browser automation round trip.
async function observe(page, mac, present) {
  await page.evaluate(({mac, present}) => {
    const list = document.getElementById("leases");
    if (list.textContent.includes(mac) === present) throw new Error("unexpected initial lease");
    window.nextLease = new Promise(resolve => {
      const observer = new MutationObserver(() => {
        if (list.textContent.includes(mac) !== present) return;
        clearTimeout(timer);
        observer.disconnect();
        resolve(true);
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
  const disconnect = await shareLan(t, dir, peer.mac);
  const {client:forwarder, translated, page} = await connectLab(t, dir, router);
  const server = Buffer.from([10,42,0,1]);
  const scope = {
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
  for (const readers of [1, 2]) {
    if (readers === 2) pages.push(await secondAdmin(page));
    const view = pages.at(-1);
    for (let n = 0; n < rounds; n++) {
      const discover = link.send(peer, DISCOVER, {flag:true});
      const requested = await link.reply(discover, OFFER);
      await observe(view, mac, true);
      const request = link.send(peer, REQUEST, {...discover, requested, selected:server});
      const [visible, address] = await Promise.all([
        view.evaluate(() => window.nextLease).then(ok => {
          assert(ok, "lease did not appear");
          return performance.now();
        }),
        link.reply(request, ACK),
      ]);
      const added = visible - request.sentAt;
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
        assert.equal(net.leases.find(row => row.mac === mac)?.address, address.join("."));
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
