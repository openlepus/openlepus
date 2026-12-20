import assert from "node:assert/strict";
import { once } from "node:events";
import { createServer } from "node:net";
import { setTimeout as delay } from "node:timers/promises";
import { chromium } from "playwright-core";
import { verifyMedia } from "./rescue-media.mjs";
import { withRescuePeer } from "./rescue-peer.mjs";

// Chrome opens a fresh connection per request. Only the ARM64 client
// creates an HTTP request on the private LAN, from its verified address.
async function listen(peer, scan, named) {
  const sockets = new Set();
  const listener = createServer(conn => {
    sockets.add(conn);
    conn.once("close", () => sockets.delete(conn));
    conn.on("error", () => conn.destroy());
    conn.setTimeout(3000, () => conn.destroy());
    let header = "";
    function accept(block) {
      header += block.toString("latin1");
      if (header.length > 8192) return conn.destroy();
      if (!header.includes("\r\n\r\n")) return;
      conn.off("data", accept);
      const [, method, target] = /^(GET|POST) (\S+) HTTP\/1\.1\r\n/.exec(header) || [];
      if (!target) return conn.destroy();
      // A named request must arrive in proxy form. Never resolve the name
      // here, tunnel CONNECT or forward an arbitrary authority or path.
      if (named && (!target.startsWith(origin + "/") ||
        !/\r\nHost: rescue\.test\r\n/i.test(header))) return conn.destroy();
      const path = named ? target.slice(origin.length) : target;
      if (path === "/check") {
        if (!scan || method !== "POST" || !header.includes("\r\nOrigin: " + origin + "\r\n")) {
          return conn.destroy();
        }
        conn.setTimeout(30000);
      } else if (method !== "GET") return conn.destroy();
      if (!peer.open(path, conn)) return conn.destroy();
      if (path === "/events") conn.setTimeout(10000);
    }
    conn.on("data", accept);
  });
  listener.listen(0, "127.0.0.1");
  await once(listener, "listening");
  const loopback = "http://127.0.0.1:" + listener.address().port;
  const origin = named ? "http://rescue.test" : loopback;
  return {
    origin,
    proxy:named ? {server:loopback} : undefined,
    async close() {
      for (const socket of sockets) socket.destroy();
      const closed = once(listener, "close");
      listener.close();
      await closed;
    },
  };
}

const headings = {
  unverified:["未发现已知磁盘布局"],
  missing:["未检测到系统盘", "No system disk detected"],
  damaged:["两个系统槽均无有效镜像头", "Neither slot has a valid image header"],
};

async function checkScan(page, session, peer, stream, origin, progress) {
  // Trigger renewal only after Chrome has received the busy snapshot. A
  // deferred reply after the full disk read does not count as overlap.
  const checking = once(session, "Network.eventSourceMessageReceived");
  const [response] = await Promise.all([
    page.waitForResponse(r => r.url() === origin + "/check", {timeout:30000}),
    page.locator("#check").click(),
    checking.then(async ([event]) => {
      assert.equal(event.requestId, stream.id);
      assert.equal(event.data, "unverified checking");
      await peer.renew();
      await progress();
      assert(!stream.events.some(e => e.data === "blank idle"), "renewal completed after the scan");
    }),
  ]);
  assert.equal(response.status(), 204);
  await page.locator('h1[data-state="blank"]').waitFor();
  assert.equal(await page.locator("#check").count(), 0);
  const blank = stream.events.at(-1);
  assert.equal(blank.data, "blank idle");
  return blank;
}

async function checkPage(t, page, peer, origin, mode, media, progress) {
  const session = await page.context().newCDPSession(page);
  await session.send("Network.enable");
  const streams = [], pages = [], errors = [];
  session.on("Network.requestWillBeSent", e => {
    if (e.request.url === origin + "/events") {
      streams.push({start:e.timestamp, id:e.requestId, events:[]});
    }
    if (e.type === "Document") pages.push({start:e.timestamp, id:e.requestId});
  });
  session.on("Network.responseReceived", e => {
    const record = [...pages, ...streams].find(r => r.id === e.requestId);
    if (record) record.status = e.response.status;
  });
  session.on("Network.loadingFinished", e => {
    const doc = pages.find(r => r.id === e.requestId);
    if (doc) doc.ms = 1000 * (e.timestamp - doc.start);
  });
  session.on("Network.eventSourceMessageReceived", e => {
    streams.find(s => s.id === e.requestId)?.events.push(e);
  });
  page.on("pageerror", e => errors.push(e.message));
  await page.route("**/*", route => {
    const url = new URL(route.request().url());
    if (url.origin === origin) return route.continue();
    errors.push(url.href);
    return route.abort();
  });
  page.setDefaultTimeout(10000);

  const scan = media === "unverified";
  for (const [index, lang] of (scan ? ["zh-CN"] : ["zh-CN", "en"]).entries()) {
    const path = index ? "/en" : "/";
    if (index) {
      await page.setViewportSize({width:1024, height:768});
      await page.locator("#language").click();
      await page.waitForURL(origin + path);
    } else {
      assert.equal((await page.goto(origin)).status(), 200);
    }
    await page.locator('#activity[data-state="idle"]').waitFor({state:"attached"});
    assert.equal(page.url(), origin + path);
    assert.equal(await page.locator("html").getAttribute("lang"), lang);
    assert.equal(await page.locator("h1").getAttribute("data-state"), media);
    assert.equal(await page.locator("h1").textContent(), headings[media][index]);
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth && document.images[0].naturalWidth > 0));
    assert.equal(pages.length, index + 1);
    const doc = pages[index];
    assert(doc.status === 200 && doc.ms >= 0 && doc.ms < 3000, JSON.stringify(doc));
    const stream = streams[index];
    assert(stream && stream.status === 200 && stream.events.length === 1);
    const first = stream.events[0];
    const firstMs = 1000 * (first.timestamp - stream.start);
    assert(firstMs >= 0 && firstMs < 3000, "first event after " + firstMs + " ms");
    assert.equal(first.data, media + " idle");

    // Keep the original EventSource open across repeated full page reads
    // and two renewals per lease. A repeated SIGUSR1 can reuse the same
    // transaction ID and receive only the remaining lifetime as a retry.
    const renewHere = mode !== "static" && index === (media === "missing" ? 0 : 1);
    for (let i = 0; !scan && i < 5; i++) {
      const refresh = page.evaluate(async () => {
        const response = await fetch(location.href, {cache:"no-store"});
        return response.status === 200 && (await response.text()).includes("</html>");
      });
      const [ok] = await Promise.all([refresh, i === 2 && renewHere ? peer.renew() : null]);
      if (i === 2 && renewHere) {
        // Cross a whole second before retrying so the ACK has a shorter TTL.
        await delay(1200);
        await peer.renew();
      }
      assert(ok);
      await delay(400);
    }
    const previous = scan ? await checkScan(page, session, peer, stream, origin, progress) : first;
    if (scan) {
      t.diagnostic("Renewed during scan, checking to blank in " +
        Math.round(1000 * (previous.timestamp - stream.events[1].timestamp)) + " ms");
    }
    const limit = performance.now() + 10000;
    while (stream.events.at(-1) === previous && performance.now() < limit) await delay(30);
    assert.equal(streams.length, index + 1, "event stream reconnected");
    const next = stream.events.at(-1);
    assert.notEqual(next, previous, "missing fresh heartbeat");
    assert.equal(next.data, previous.data);
    const gap = 1000 * (next.timestamp - previous.timestamp);
    assert(gap >= 4000 && gap < 10000);
    t.diagnostic(lang + " HTTP " + Math.round(doc.ms) + " ms, first event " +
      Math.round(firstMs) + " ms, heartbeat " + Math.round(gap) + " ms");
  }
  assert.deepEqual(errors, []);
}

export async function checkRescueBrowser(t, dir, {mode, media, progress}) {
  await withRescuePeer(t, dir, mode, async peer => {
    const bridge = await listen(peer, media === "unverified", mode === "dns");
    let browser;
    try {
      const args = ["--disable-background-networking", "--dns-prefetch-disable"];
      if (!bridge.proxy) args.push("--no-proxy-server");
      browser = await chromium.launch({channel:"chrome", args, proxy:bridge.proxy});
      const page = await browser.newPage({viewport:{width:390, height:844}});
      await Promise.race([checkPage(t, page, peer, bridge.origin, mode, media, progress), peer.failed]);
    } finally {
      await Promise.all([browser?.close(), bridge.close()]);
    }
  });
}

export function checkRescueScan(t, dir, {mode = "dhcp"} = {}) {
  return checkRescueBrowser(t, dir, {mode, media:"unverified", async progress() {
    // Serial and browser events can arrive out of order. Check the disk
    // itself after the ACK (and the fresh lookup in DNS mode).
    const bytes = await verifyMedia(dir + "/qmp", 1);
    t.diagnostic("read after " + (mode === "dns" ? "renewal and lookup" : "renewal") + " " + bytes + " bytes");
    assert(bytes >= 1024 * 1024 && bytes < 145 * 1024 * 1024);
  }});
}
