import assert from "node:assert/strict";
import { buildPath } from "./artifacts.mjs";

// Load the generated system page and real Wasm client. No request reaches
// a router. Deterministic observations keep the clock independent of Chrome.
export async function dashboard(t, browser, language, {
  radioOnly = false, fixedTime, origin = "http://127.0.0.1",
} = {}) {
  const page = await browser.newPage({
    locale: language, timezoneId: "Asia/Shanghai", viewport: {width: 390, height: 844},
    hasTouch: true, reducedMotion: "reduce", serviceWorkers: "block",
  });
  if (fixedTime) await page.clock.setFixedTime(fixedTime);
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  t.after(async () => {
    await page.close();
    assert.deepEqual(errors, []);
  });
  const files = new Map([
    ["/", buildPath(`pages/system-${language}.html`)],
    ["/style.css", buildPath("pages/style.css")],
    ["/web.wasm", buildPath("wasm-gc/debug/build/openlepus/dashboard/dashboard.wasm")],
  ]);
  for (const name of ["bridge.js", "transfer.js", "mark.webp", "gateway.webp", "icons.svg"])
    files.set("/" + name, "apps/dashboard/public/" + name);
  await page.route("**/*", route => {
    const url = new URL(route.request().url());
    if (url.origin !== origin || !files.has(url.pathname) || route.request().method() !== "GET") {
      errors.push("unexpected request " + url.pathname);
      return route.abort();
    }
    return route.fulfill({path: files.get(url.pathname)});
  });
  const network = {
    controller:"Current",
    wan: {address:"192.0.2.2/24", rx:"100", tx:"200"},
    lan: {address:"10.42.0.1/24", rx:"200", tx:"100"},
    online:true,
    evidence:{sampled_at:"100", internet:"Unverified", wired_dhcp_epoch:"100",
      gateway_ping:{target:"192.0.2.1",at:"100",result:"Reply"},
      radio:{source:"AccessPoint",at:"100",state:"Ready",stations_known:true}},
    settings:{wan:"192.0.2.2",gateway:"192.0.2.1",lan:"10.42.0.1",
      first:"10.42.0.100", last:"10.42.0.150", allow_http:true},
    wireless:{enabled:true, ssid:"Example", stations:[], deadline:0, notice:""},
    release:"test", slot:"A", trial:false, deadline:0, leases:[],
  };
  const data = {
    "network.status":network, "system.uptime":"100", "system.hostname":"example",
    "system.memory":{total_bytes:"536870912",available_bytes:"268435456"},
    "system.maintenance":"Idle",
  };
  const topics = new Set();
  const watches = [];
  let journal;
  const history = (data, watch = watches.at(-1)) => journal.send(JSON.stringify({
    type:"history", watch, data,
  }));
  const progress = (stage, watch = watches.at(-1)) => journal.send(JSON.stringify({
    type:"progress", watch, stage,
  }));
  let send, interrupt, onMemoryRemoved, onRefresh;
  const memoryRemoved = new Promise(resolve => { onMemoryRemoved = resolve; });
  const refresh = new Promise(resolve => { onRefresh = resolve; });
  await page.routeWebSocket("**/api/v1/ws", socket => {
    let revision = 0;
    interrupt = () => socket.send('{"type":"unavailable"}');
    send = (type, keys) => socket.send(JSON.stringify({
      type, revision:String(++revision), data:Object.fromEntries([...keys].map(k => [k,data[k]])),
    }));
    socket.onMessage(message => {
      const cmd = JSON.parse(message);
      if (cmd.type === "refresh") return onRefresh();
      if (cmd.type === "watch-history" || cmd.type === "unwatch-history") {
        journal = socket;
        watches.push(cmd.watch ?? null);
        return;
      }
      for (const topic of cmd.topics) {
        if (cmd.type === "subscribe") topics.add(topic);
        else {
          topics.delete(topic);
          if (topic === "system.memory") onMemoryRemoved();
        }
      }
      if (topics.size) send("snapshot",topics);
    });
  });
  if (radioOnly) {
    // Mount just the generated summary before bridge.js starts the client.
    // Retain the shared page header for connection and controller status.
    await page.addInitScript(() => {
      document.addEventListener("readystatechange", () => {
        if (document.readyState !== "interactive") return;
        document.querySelector(".dashboard").replaceChildren(document.querySelector(".wireless"));
        document.querySelector("#wifi-toggle").remove();
        document.querySelector("#wifi-editor").remove();
      });
    });
  }
  await page.goto(origin);
  await page.locator("#status[data-state=fresh]").waitFor();
  assert.deepEqual([...topics].sort(), radioOnly ? ["network.status","system.uptime"] :
    ["network.status","system.hostname","system.maintenance","system.uptime"]);
  const push = (changes = {}) => {
    Object.assign(data, changes);
    send("update", ["network.status", ...Object.keys(changes)]);
  };
  const tick = seconds => {
    network.traffic = {at_ms:String(1000 * seconds), interval_ms:"1000",
      download_bps:(seconds - 100) * 1e6, upload_bps:0};
    push({"system.uptime":String(seconds)});
  };
  return {page, network, topics, push, tick, watches, history, progress, memoryRemoved, interrupt, refresh,
    closeHistory: (code, reason) => journal.close({code, reason}),
    resume: () => send("snapshot", topics)};
}
