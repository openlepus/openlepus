import assert from "node:assert/strict";
import {createServer} from "node:http";
import {once} from "node:events";
import {readFile} from "node:fs/promises";
import test from "node:test";
import {chromium} from "playwright-core";
import {buildPath} from "./artifacts.mjs";

// Real browser transport, adapter and Wasm decoder, with an independent server.
// A stalled opening request differs from a live stream missing its heartbeat.
for (const [lang, reconnect] of [
  ["en", "Reconnecting to the device…"],
  ["zh-CN", "正在重新连接设备…"],
]) for (const stall of ["headers", "snapshot"]) {
  test("Rescue bounds the first snapshot after reconnect: " + stall + " " + lang, {timeout:20000}, async t => {
    const script = await readFile("apps/dashboard/public/diagnostics.js");
    const wasm = await readFile(buildPath("wasm-gc/release/build/openlepus/dashboard/diagnostics/diagnostics.wasm"));
    const streams = [], sockets = new Set();
    let posts = 0;
    const server = createServer((req, res) => {
      if (req.method !== "GET") {
        posts++;
        res.writeHead(405).end();
      } else if (req.url === "/diagnostics.js") {
        res.writeHead(200, {"Content-Type":"text/javascript"}).end(script);
      } else if (req.url === "/diagnostics.wasm") {
        res.writeHead(200, {"Content-Type":"application/wasm"}).end(wasm);
      } else if (req.url === "/events") {
        const stream = {res, closed:false};
        streams.push(stream);
        res.on("close", () => { stream.closed = true; });
        if (streams.length !== 2 || stall === "snapshot") {
          res.writeHead(200, {"Content-Type":"text/event-stream", "Cache-Control":"no-store"});
          res.flushHeaders();
        }
        if (streams.length !== 2) res.write("data: unverified idle\n\n");
      } else {
        res.writeHead(200, {"Content-Type":"text/html"}).end(`<!doctype html>
          <html lang="${lang}"><head><link rel=icon href="data:,"></head><body>
          <h1></h1><span id=activity role=status></span><p id=media-note></p>
          <progress id=write-progress hidden></progress>
          <form action=/check method=post><button id=check disabled>Check entire disk</button></form>
          <script type=module src=/diagnostics.js></script></body></html>`);
      }
    });
    server.on("connection", socket => {
      sockets.add(socket);
      socket.on("close", () => sockets.delete(socket));
    });
    t.after(async () => {
      const closed = once(server, "close");
      server.close();
      for (const socket of sockets) socket.destroy();
      await closed;
    });
    server.listen(0, "127.0.0.1");
    await once(server, "listening");
    const browser = await chromium.launch({channel:"chrome"});
    t.after(() => browser.close());
    const page = await browser.newPage({serviceWorkers:"block"});
    page.setDefaultTimeout(2000);
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    // Keep the trace independent of both server counters and the rendered state.
    const session = await page.context().newCDPSession(page);
    await session.send("Network.enable");
    const trace = [];
    session.on("Network.requestWillBeSent", ({request, requestId}) => {
      if (new URL(request.url).pathname === "/events")
        trace.push({id:requestId, method:request.method, messages:0});
    });
    session.on("Network.eventSourceMessageReceived", ({requestId}) => {
      const stream = trace.find(row => row.id === requestId);
      if (stream) stream.messages++;
    });
    t.after(() => t.diagnostic(JSON.stringify({trace, posts, errors})));
    await page.clock.install({time:new Date("2026-01-01T00:00:00Z")});
    await page.clock.pauseAt(new Date("2026-01-01T00:00:01Z"));
    await page.goto("http://127.0.0.1:" + server.address().port);
    const check = page.locator("#check");
    const idle = page.locator('#activity[data-state="idle"]');
    const stale = page.locator('#activity[data-state="stale"]');
    await idle.waitFor({state:"attached"});
    assert(await check.isEnabled());
    const requests = async count => {
      for (let i = 0; i < 100 && streams.length < count; i++)
        await new Promise(resolve => setTimeout(resolve, 10));
      assert.equal(streams.length, count, "expected a fresh event request");
    };
    streams[0].res.destroy();
    await stale.waitFor({state:"attached"});
    assert.equal(await stale.textContent(), reconnect);
    assert(await check.isDisabled());
    await page.clock.runFor(1000);
    await requests(2);
    await page.clock.runFor(3000);
    assert(await check.isDisabled(), "a silent connection cannot restore authority");
    await page.clock.runFor(1000);
    await requests(3);
    assert(streams[1].closed, "retire the stalled connection before retrying");
    await idle.waitFor({state:"attached"});
    assert(await check.isEnabled());
    // After the first snapshot, retain the existing three-heartbeat window.
    await page.clock.runFor(14999);
    assert(await check.isEnabled());
    await page.clock.runFor(1);
    await stale.waitFor({state:"attached"});
    assert.equal(await stale.textContent(), reconnect);
    assert(await check.isDisabled());
    assert.equal(posts, 0, "recovery never submits a disk check or write");
    assert.deepEqual(trace.map(row => [row.method, row.messages]), [
      ["GET", 1], ["GET", 0], ["GET", 1],
    ]);
    assert.deepEqual(errors, []);
  });
}

// A live event stream can outlast a stalled Wasm body. Keep the form inert
// until a fresh observation and a complete module are both available.
for (const lang of ["en", "zh-CN"]) {
  test("Rescue retires a stalled transfer module " + lang, {timeout:20000}, async t => {
    const assets = new Map();
    for (const [js, wasm] of [["diagnostics", "diagnostics"], ["transfer", "recovery"]]) {
      assets.set("/"+js+".js", await readFile("apps/dashboard/public/"+js+".js"));
      assets.set("/"+wasm+".wasm", await readFile(buildPath(
        "wasm-gc/release/build/openlepus/dashboard/"+wasm+"/"+wasm+".wasm")));
    }
    let events, loads = 0, posts = 0;
    const server = createServer((req, res) => {
      if (req.method !== "GET") {
        posts++;
        res.writeHead(405).end();
      } else if (req.url === "/events") {
        events = res;
        res.writeHead(200, {"Content-Type":"text/event-stream"});
        res.write("data: blank idle\n\n");
      } else if (assets.has(req.url)) {
        const data = assets.get(req.url);
        const mime = req.url.endsWith(".js") ? "text/javascript" : "application/wasm";
        res.writeHead(200, {"Content-Type":mime, "Content-Length":data.length});
        if (req.url === "/recovery.wasm" && ++loads === 1) res.write(data.subarray(0, 8));
        else res.end(data);
      } else {
        res.writeHead(200, {"Content-Type":"text/html"}).end(`<!doctype html>
          <html lang="${lang}"><head><link rel=icon href="data:,"></head><body>
          <h1></h1><span id=activity></span><p id=media-note></p><progress id=write-progress></progress>
          <input id=bundle disabled><input id=approval disabled><input id=approve disabled>
          <button id=install disabled>Install</button><progress id=upload-progress></progress>
          <script type=module src=/diagnostics.js></script></body></html>`);
      }
    });
    server.listen(0, "127.0.0.1");
    await once(server, "listening");
    t.after(() => { server.close(); server.closeAllConnections(); });
    const browser = await chromium.launch({channel:"chrome"});
    t.after(() => browser.close());
    const page = await browser.newPage();
    await page.clock.install({time:new Date("2026-01-01T00:00:00Z")});
    await page.clock.pauseAt(new Date("2026-01-01T00:00:01Z"));
    const started = page.waitForResponse("**/recovery.wasm");
    await page.goto("http://127.0.0.1:" + server.address().port);
    await started;
    const failed = page.waitForEvent("requestfailed", {
      predicate:r => r.url().endsWith("/recovery.wasm"), timeout:3000,
    });
    await page.clock.runFor(10000);
    await failed;
    await page.clock.resume();
    assert.equal(loads, 1);
    assert(await page.locator("#install").isDisabled());
    events.write("data: blank checking\n\n");
    await page.waitForFunction(() => !!document.querySelector("#install").onclick, null,
      {polling:50, timeout:3000});
    assert.equal(await page.locator("#activity").getAttribute("data-state"), "checking");
    assert(await page.locator("#install").isDisabled());
    events.write("data: blank idle\n\n");
    await page.locator("#install:enabled").waitFor({timeout:3000});
    assert.equal(loads, 2);
    assert.equal(posts, 0);
  });
}
