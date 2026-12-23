import {execFileSync} from "node:child_process";
import {createServer} from "node:http";
import {once} from "node:events";
import {readFile} from "node:fs/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";

execFileSync("moon", [
  "-C", "tests/e2e/browser", "build", "--target", "js", "--deny-warn",
], {stdio:"inherit"});
const {rescueReconnect, rescueTransfer} = await import("./browser/_build/js/debug/build/browser.js");

// Node owns the independent loopback server and the test runner deadline.
async function listen(t, server) {
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(async () => {
    const closed = once(server, "close");
    server.close();
    server.closeAllConnections();
    await closed;
  });
  return "http://127.0.0.1:" + server.address().port;
}

for (const lang of ["en", "zh-CN"]) for (const stall of ["headers", "snapshot"]) {
  test("Rescue bounds the first snapshot after reconnect: " + stall + " " + lang, {timeout:20000}, async t => {
    const script = await readFile("apps/dashboard/public/diagnostics.js");
    const wasm = await readFile(buildPath("wasm-gc/release/build/openlepus/dashboard/diagnostics/diagnostics.wasm"));
    const streams = [];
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
    const url = await listen(t, server);
    await rescueReconnect(url, t.signal, lang,
      () => posts,
      () => streams.length,
      () => streams[0].res.destroy(),
      () => streams[1].closed,
      message => t.diagnostic(message),
    );
  });
}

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
    const url = await listen(t, server);
    await rescueTransfer(url, t.signal,
      () => posts,
      () => loads,
      state => events.write("data: blank " + state + "\n\n"),
    );
  });
}
