import assert from "node:assert/strict";
import { buildPath } from "./artifacts.mjs";
import { initialWired } from "./wired-settings.mjs";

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
    settings:{...initialWired},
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
  let revision = 0, lastSelection, outage = false, rejection;
  let onMemoryRemoved, onRefresh;
  const memoryRemoved = new Promise(resolve => { onMemoryRemoved = resolve; });
  const refresh = new Promise(resolve => { onRefresh = resolve; });
  const values = (type, keys) => ({
    type, revision:String(++revision), data:Object.fromEntries([...keys].map(k => [k,data[k]])),
  });
  const publish = frame => page.evaluate(value => window.emitEvent(value), frame);
  const history = (data, watch = watches.at(-1)) => publish({type:"history", watch, data});
  const progress = (stage, watch = watches.at(-1)) => publish({type:"progress", watch, stage});
  const interrupt = () => {
    outage = true;
    return publish({type:"unavailable"});
  };
  const resume = () => {
    outage = false;
    return publish(values("snapshot", topics));
  };
  const closeHistory = async (status, code) => {
    // Fail the next request at admission. Only a new request can carry
    // an HTTP error after the current stream has started.
    rejection = status ? {status, code} : undefined;
    outage = false;
    lastSelection = undefined;
    await page.evaluate(() => window.emitEvent(null));
  };
  await page.exposeFunction("selectReadings", (selection, first) => {
    const {topics:selected, watch} = selection;
    if (topics.has("system.memory") && !selected.includes("system.memory")) onMemoryRemoved();
    topics.clear();
    for (const topic of selected) topics.add(topic);
    if (watch || (!first && lastSelection?.watch)) watches.push(watch ?? null);
    const refreshing = !first && JSON.stringify(lastSelection) === JSON.stringify(selection);
    lastSelection = selection;
    revision = 0;
    if (rejection) {
      const failure = rejection;
      rejection = lastSelection = undefined;
      return failure;
    }
    if (refreshing) {
      onRefresh();
      return {};
    }
    return {frame:outage ? {type:"unavailable"} : values("snapshot", topics)};
  });
  await page.addInitScript(() => {
    const original = window.fetch;
    let first = true;
    window.fetch = async (input, options) => {
      if (input !== "/api/v1/events") return original(input, options);
      const {signal, body} = options;
      const selected = window.selectReadings(JSON.parse(body), first);
      first = false;
      const {frame, status, code} = await selected;
      signal.throwIfAborted();
      if (status) return new Response(null, {status, headers:{"X-OpenLepus-Code":code}});
      const stream = new ReadableStream({
        start(controller) {
          window.emitEvent = frame => {
            if (signal.aborted) return;
            if (!frame) return controller.close();
            controller.enqueue(new TextEncoder().encode("data: " + JSON.stringify(frame) + "\n\n"));
          };
          signal.addEventListener("abort", () => controller.error(signal.reason), {once:true});
          if (frame) window.emitEvent(frame);
        },
      });
      return new Response(stream, {headers:{"Content-Type":"text/event-stream"}});
    };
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
    return publish(values("update", ["network.status", ...Object.keys(changes)]));
  };
  const tick = seconds => {
    network.traffic = {at_ms:String(1000 * seconds), interval_ms:"1000",
      download_bps:(seconds - 100) * 1e6, upload_bps:0};
    push({"system.uptime":String(seconds)});
  };
  return {page, network, topics, push, tick, watches, history, progress, memoryRemoved, interrupt, refresh,
    closeHistory, resume};
}
