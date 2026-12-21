import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { createInterface } from "node:readline";
import test from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { chromium } from "playwright-core";
import { buildPath } from "./artifacts.mjs";
import { observeDashboard } from "./observations.mjs";

const executable = buildPath("llvm/debug/build/openlepus/manager/manager.exe");

async function start(t, port) {
  const child = spawn(executable, [], {
    env: { ...process.env, OPENLEPUS_PORT: String(port) },
    stdio: ["ignore", "pipe", "ignore"],
  });
  const closed = new Promise(resolve => child.once("close", resolve));
  const stop = async () => {
    if (!child.pid || child.exitCode !== null || child.signalCode) return;
    child.kill();
    const timer = setTimeout(() => child.kill("SIGKILL"), 2000);
    try { await closed; } finally { clearTimeout(timer); }
  };
  t.after(stop);

  const lines = createInterface({ input: child.stdout });
  child.once("error", error => lines.emit("error", error));
  const [line] = await Promise.race([
    once(lines, "line", { signal: AbortSignal.timeout(5000) }),
    closed.then(() => { throw new Error("Exited before announcing a port"); }),
  ]).catch(() => { throw new Error("Service startup failed. Check the LLVM build, assets and port."); });
  const match = line.match(/http:\/\/127\.0\.0\.1:(\d+)\//);
  assert(match && Number(match[1]) > 0, "Service did not announce a loopback URL");
  if (port) assert.equal(Number(match[1]), port, "Service restarted on a different port");
  return { url: match[0], stop };
}

test("Linux dashboard subscribes, survives outages and reloads offline", { timeout: 60_000 }, async t => {
  const { url, stop } = await start(t, 0);
  const api = url + "api/v1/system";
  const sample = await fetch(api, { signal: AbortSignal.timeout(3000) }).then(response => {
    if (!response.ok) throw new Error();
    return response.json();
  }).catch(() => { throw new Error("HTTP check failed for GET /api/v1/system"); });

  t.diagnostic("Checking browser startup and recovery from the initial failure");
  const browser = await chromium.launch({ channel: "chrome", timeout: 30_000 });
  t.after(() => browser.close());
  t.diagnostic("Chrome " + browser.version());
  const page = await browser.newPage({ locale: "zh-CN", serviceWorkers: "block" });
  page.setDefaultTimeout(8500);
  const state = (name, timeout) => page.locator('#status[data-state="' + name + '"]').waitFor({ timeout });
  const readings = () => page.evaluate(() => ({
    name: document.querySelector("#hostname").textContent,
    total: document.querySelector("#total").dataset.bytes,
    available: document.querySelector("#available").dataset.bytes,
    uptime: document.querySelector("#uptime").dataset.seconds,
  }));

  const endpoint = url.replace("http:", "ws:") + "api/v1/ws";
  let external = false;
  let pageError = false;
  let navigations = 0;
  let statusRequests = 0;
  page.on("pageerror", () => { pageError = true; });
  page.on("framenavigated", frame => { if (frame === page.mainFrame()) navigations++; });
  await page.route("**/*", route => {
    const target = route.request().url();
    if (!target.startsWith(url)) {
      external = true;
      return route.abort();
    }
    if (new URL(target).pathname === "/api/v1/system") {
      statusRequests++;
      return route.abort();
    }
    return route.continue();
  });

  // Keep the real handshake and service. Delay subscription during outages
  // so that even a fast reconnect cannot hide a missing or stale reading.
  const sessions = [];
  const open = new Set();
  let peak = 0;
  page.on("websocket", ws => {
    open.add(ws);
    peak = Math.max(peak, open.size);
    ws.on("close", () => open.delete(ws));
  });
  let held = true;
  const waiting = [];
  const resume = () => {
    held = false;
    for (const send of waiting.splice(0)) send();
  };
  await page.routeWebSocket("**/*", socket => {
    if (socket.url() !== endpoint) {
      external = true;
      return socket.close();
    }
    const server = socket.connectToServer();
    const session = { socket, commands: [], muted: false, updates: 0 };
    sessions.push(session);
    socket.onMessage(message => {
      const command = JSON.parse(message);
      session.commands.push(command);
      if (held && command.type === "subscribe") {
        waiting.push(() => server.send(message));
        if (sessions.length === 1) socket.send('{"type":"unavailable"}');
      } else {
        server.send(message);
      }
    });
    server.onMessage(message => {
      if (session.muted) return;
      const frame = JSON.parse(message);
      if (frame.type === "update") session.updates++;
      if (frame.revision) session.revision = frame.revision;
      socket.send(message);
    });
  });
  const subscribed = () => {
    const current = sessions.at(-1);
    assert.deepEqual(current.commands.map(c => c.type), ["subscribe"]);
    assert.deepEqual([...current.commands[0].topics].sort(),
      ["system.hostname", "system.memory", "system.uptime"]);
    return current;
  };

  // Exercise the clipboard boundary without writing to the host clipboard.
  await page.addInitScript(() => {
    Object.defineProperty(navigator, "clipboard", { value: {
      async writeText(value) {
        if (value !== document.querySelector("#hostname").textContent) throw Error();
      },
    } });
  });
  await page.goto(url + "#socket");
  await state("unavailable");
  assert.match(await page.locator("#feedback").textContent(), /不可用/);
  assert(!(await readings()).total, "Unavailable readings must not become zero");
  for (const id of ["hostname", "uptime", "total", "available"]) {
    assert((await page.locator("#" + id).innerText()) === "—", "Expected an empty reading");
  }
  assert(await page.locator("#copy").isDisabled());
  resume();
  await state("fresh");
  await page.locator("#copy").click();
  await page.getByText("已复制主机名").waitFor();
  const first = await readings();
  // Use boolean assertions to avoid printing host data in CI.
  assert(first.name === sample.hostname && first.total === sample.memory_total_bytes,
    "Browser values do not match the live API");
  assert(/^\d+$/.test(first.available) && BigInt(first.available) <= BigInt(first.total));
  const [amount, unit] = (await page.locator("#total").innerText()).split(" ");
  const scale = { B: 1, KiB: 1024, MiB: 1024 ** 2, GiB: 1024 ** 3 }[unit];
  assert(Math.abs(Number(first.total) / scale - Number(amount)) <= 0.005001,
    "Visible memory figure does not match the API after rounding");
  const live = subscribed();
  await page.waitForFunction(previous =>
    Number(document.querySelector("#uptime").dataset.seconds) > Number(previous), first.uptime);
  assert(live.updates > 0, "Uptime should advance via a pushed update");
  assert.equal(sessions.length, 1, "Automatic updates should share one socket");

  t.diagnostic("Checking the subscription-only dashboard and local history controls");
  assert.equal(await page.getByRole("button", { name: "刷新" }).count(), 0);
  assert.equal(await page.locator("#feedback").textContent(), "");
  assert.match(await page.locator("#updated").textContent(), /更新于 \d\d:\d\d:\d\d/);
  await page.waitForFunction(() => Number(document.querySelector("#chart").dataset.points) >= 2);
  assert((await page.locator("#line").getAttribute("d")).includes("C"));
  for (const range of [300, 900, 60]) {
    const button = page.locator("#range" + range);
    await button.click();
    assert.equal(await button.getAttribute("aria-pressed"), "true");
  }
  await page.locator("#plot").press("ArrowLeft");
  assert(await page.locator("#sample-time").isVisible());
  await page.locator("#plot").press("Escape");
  assert(!await page.locator("#sample-time").isVisible());
  const scheme = () => page.evaluate(() => getComputedStyle(document.documentElement).colorScheme);
  assert.equal(await scheme(), "light");
  await page.getByLabel("切换深色模式").click();
  assert.equal(await scheme(), "dark");
  assert.equal(await page.locator("#theme-icon").getAttribute("href"), "/icons.svg#sun");
  assert.equal(await page.locator("html").getAttribute("data-theme"), "dark");
  await page.getByRole("button", { name: "看板说明" }).click();
  await page.getByRole("dialog").waitFor();
  await page.keyboard.press("Escape");
  for (const width of [320, 390, 820, 1280]) {
    await page.setViewportSize({ width, height: 800 });
    const columns = await page.locator(".dashboard").evaluate(node =>
      getComputedStyle(node).gridTemplateColumns.split(" ").length);
    if (width <= 800) {
      const gutter = await page.locator(".device h2").evaluate(node => node.getBoundingClientRect().left);
      assert(gutter <= 16, "Stacked mobile gutters at " + width);
    }
    assert.equal(columns, width <= 800 ? 1 : 2, "Unexpected dashboard layout at " + width);
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
      "Layout overflow at width " + width);
    assert(await page.evaluate(() => [...document.images].every(img => img.naturalWidth > 0)),
      "Local image failed to load");
    assert.deepEqual(await page.evaluate(() => [...document.querySelectorAll(".icon")]
      .filter(icon => icon.checkVisibility() && icon.getBBox().width === 0)
      .map(icon => icon.querySelector("use").getAttribute("href"))), []);
  }
  assert.equal(sessions.length, 1);
  assert.equal(live.commands.length, 1, "Viewing history should not request additional data");

  t.diagnostic("Checking malformed readings");
  held = true;
  live.muted = true;
  const beforeInvalid = await readings();
  live.socket.send(JSON.stringify({
    type: "update",
    revision: String(BigInt(live.revision) + 1n),
    data: { "system.hostname": "bad", "system.uptime": "1_0" },
  }));
  await state("stale", 2500);
  assert.match(await page.locator("#feedback").textContent(), /过期/);
  assert(JSON.stringify(beforeInvalid) === JSON.stringify(await readings()),
    "Invalid update changed the displayed readings");
  resume();
  await state("fresh");
  assert.equal(sessions.length, 2, "Malformed data should trigger a new subscription");

  t.diagnostic("Checking silent socket timeout and resubscription");
  const silent = subscribed();
  silent.muted = true;
  held = true;
  const started = performance.now();
  silent.socket.send('{"type":"heartbeat"}');
  const last = await readings();
  await state("stale");
  assert(performance.now() - started >= 4500, "Connection failed before the silence timeout");
  assert(JSON.stringify(last) === JSON.stringify(await readings()), "Last valid sample was lost");
  resume();
  await state("fresh");
  assert.equal(sessions.length, 3, "Timeout should replace a silent socket");
  subscribed();

  t.diagnostic("Checking same-port restart and offline reload");
  const prior = sessions.length;
  sessions.at(-1).muted = true;
  const beforeStop = await readings();
  await stop();
  await state("stale", 2500);
  const beforeRestart = await readings();
  assert(JSON.stringify(beforeStop) === JSON.stringify(beforeRestart), "Disconnect lost the last sample");
  await sleep(1100);
  await start(t, Number(new URL(url).port));
  await state("fresh");
  assert(sessions.length > prior, "Restart should open a new socket");
  subscribed();
  assert(BigInt((await readings()).uptime) > BigInt(beforeRestart.uptime),
    "Restart should replace stale data with a later sample");
  assert.equal(navigations, 1, "Recovery should not require navigation");
  assert.equal(peak, 1, "Overlapping WebSocket connections");
  const previous = sessions.length;
  await page.reload();
  await state("fresh");
  assert.equal(await page.locator("html").getAttribute("data-theme"), "dark");
  assert.equal(sessions.length, previous + 1, "Reload should open one socket");
  subscribed();
  assert.equal(statusRequests, 0, "Browser requested the HTTP status API");
  assert(!external, "Dashboard attempted to load a non-loopback resource");
  assert(!pageError, "Browser execution failed");
});

// Exercise native browser WebSockets without Playwright routing. A static
// document gives both independent clients the dashboard origin without a UI.
test("subscriptions isolate readers and stop sending after unsubscribe", { timeout: 50_000 }, async t => {
  const { url, stop } = await start(t, 0);
  const browser = await chromium.launch({ channel: "chrome", timeout: 30_000 });
  t.after(() => browser.close());
  const page = await browser.newPage();
  page.setDefaultTimeout(5000);
  await page.goto(url + "style.css");
  await page.evaluate(() => {
    window.clients = ["system.hostname", "system.uptime"].map(topic => {
      const ws = new WebSocket("/api/v1/ws");
      const frames = [];
      const send = type => ws.send(JSON.stringify({ type, topics: [topic] }));
      ws.onopen = () => send("subscribe");
      ws.onmessage = ({ data }) => frames.push(JSON.parse(data));
      return { ws, frames, send };
    });
  });
  const waitFor = (index, count) => page.waitForFunction(([i, n]) =>
    window.clients[i].frames.length >= n, [index, count]);
  // Keep host data inside the browser, even on assertion failure.
  const summary = index => page.evaluate(i => window.clients[i].frames.map(frame =>
    [frame.type, frame.revision ?? null, Object.keys(frame.data ?? {})]), index);
  await Promise.all([waitFor(0, 1), waitFor(1, 1)]);
  await page.evaluate(() => window.clients[0].send("subscribe"));
  // Uptime is truncated to seconds, so a tick on a boundary can be a heartbeat.
  const nextUpdate = after => page.waitForFunction(n =>
    window.clients[1].frames.slice(n).some(f => f.type === "update"), after);
  await Promise.all([waitFor(0, 2), nextUpdate(1)]);
  assert.deepEqual((await summary(0)).slice(0, 2), [
    ["snapshot", "1", ["system.hostname"]], ["heartbeat", null, []],
  ]);
  assert.deepEqual((await summary(1)).filter(([type]) => type !== "heartbeat").slice(0, 2), [
    ["snapshot", "1", ["system.uptime"]], ["update", "2", ["system.uptime"]],
  ]);
  const [hosts, times] = await page.evaluate(() => {
    const [host, time] = window.clients;
    host.send("unsubscribe");
    return [host.frames.length, time.frames.length];
  });
  await Promise.all([waitFor(1, times + 2), nextUpdate(times)]);
  assert.equal((await summary(0)).length, hosts, "Unsubscribed reader received a frame");
  assert((await summary(1)).slice(times).every(([type]) => type === "update" || type === "heartbeat"));
  await page.evaluate(() => {
    window.clients[1].ws.close();
    window.clients[0].send("subscribe");
  });
  await waitFor(0, hosts + 1);
  assert.deepEqual((await summary(0))[hosts], ["snapshot", "2", ["system.hostname"]]);
  // Snapshot requests are still supported for other protocol consumers.
  await page.evaluate(() => window.clients[0].ws.send(JSON.stringify({ type: "refresh" })));
  await page.waitForFunction(() => window.clients[0].frames.some(f => f.revision === "3"));
  assert.deepEqual((await summary(0)).find(([, revision]) => revision === "3"),
    ["snapshot", "3", ["system.hostname"]]);
  await page.evaluate(() => window.clients[0].ws.close());
  await page.waitForFunction(() => window.clients.every(c => c.ws.readyState === WebSocket.CLOSED));
  await stop();
  // Rebind the same port after all subscribers and the server have exited.
  const restarted = await start(t, Number(new URL(url).port));
  await restarted.stop();
});

test("language selection survives reload and reconnection without affecting another browser", { timeout: 60_000 }, async t => {
  const { url, stop } = await start(t, 0);
  for (const [preference, expected] of [["fr-FR", "zh-CN"], ["zh;q=0.1,en-GB", "en"]]) {
    const response = await fetch(url, { headers: { "Accept-Language": preference } });
    assert.equal(response.headers.get("content-language"), expected);
    assert.match(response.headers.get("vary"), /Cookie, Accept-Language/i);
    const html = await response.text();
    assert(html.includes('lang="' + expected + '"'));
    assert(html.includes(expected === "en" ? "Dashboard help" : "看板说明"));
  }

  const browser = await chromium.launch({ channel: "chrome" });
  t.after(() => browser.close());
  const en = await browser.newPage({ locale: "en-US" });
  const zh = await browser.newPage({ locale: "zh-CN" });
  const writes = [];
  const fresh = async (page, lang) => {
    await page.locator('html[lang="' + lang + '"] #status[data-state="fresh"]').waitFor();
    assert.equal(await page.locator("h1").textContent(), lang === "en" ? "Overview" : "系统概览");
    assert.match(await page.locator("#updated").textContent(), lang === "en" ? /^Updated / : /^更新于 /);
  };
  for (const page of [en, zh]) {
    page.setDefaultTimeout(10000);
    page.on("request", req => {
      if (!req.url().startsWith(url) || (req.method() !== "GET" && req.url() !== url + "api/v1/events")) writes.push(req.url());
    });
    await page.goto(url);
  }
  await fresh(en, "en");
  await fresh(zh, "zh-CN");
  assert.equal(await en.locator("#hostname").textContent(), await zh.locator("#hostname").textContent());
  await en.getByRole("button", { name: "Dashboard help" }).click();
  await en.getByRole("button", { name: "Close", exact: true }).click();
  for (const width of [1280, 390, 320]) {
    await en.setViewportSize({ width, height: 844 });
    assert(await en.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    assert(await en.locator("#language").isVisible());
  }
  await en.locator("#language").click();
  await fresh(en, "zh-CN");
  await zh.locator("#language").click();
  await fresh(zh, "en");
  await Promise.all([en.reload(), zh.reload()]);
  await fresh(en, "zh-CN");
  await fresh(zh, "en");
  await stop();
  await zh.locator('#status[data-state="stale"]').waitFor();
  assert.match(await zh.locator("#feedback").textContent(), /Retrying/);
  await start(t, Number(new URL(url).port));
  await fresh(en, "zh-CN");
  await fresh(zh, "en");
  assert.deepEqual(writes, []);
});

test("HTTP replies keep stable codes and localize only the text", async t => {
  const { url } = await start(t, 0);
  for (const [method, status, code, en, zh] of [
    ["GET", 404, "not_found", "Resource not found.", "找不到请求的资源"],
    ["POST", 405, "method", "Method not allowed.", "请求方法不受支持"],
  ]) {
    for (const [language, expected] of [["en", en], ["zh-CN", zh]]) {
      const response = await fetch(url + "missing", {
        method, headers: { "Accept-Language": language }, signal: AbortSignal.timeout(3000),
      });
      assert.equal(response.status, status);
      assert.equal(response.headers.get("content-language"), language);
      assert.equal(response.headers.get("x-openlepus-code"), code);
      assert.deepEqual(JSON.parse(response.headers.get("x-openlepus-params")), {});
      assert.equal(await response.text(), expected);
    }
  }
});

test("HTTP/1.1 observation batches yield connections and recover across eight same-origin tabs",
  {timeout:60000}, async t => {
    const {url, stop} = await start(t, 0);
    const browser = await chromium.launch({channel:"chrome"});
    t.after(() => browser.close());
    const context = await browser.newContext({locale:"en"});
    const fresh = page => page.locator('#status[data-state="fresh"]').waitFor({timeout:12000});
    const counts = new Map();
    let upgrades = 0;
    const tabs = await Promise.all(Array.from({length:8}, async () => {
      const page = await context.newPage();
      await observeDashboard(page);
      page.on("websocket", () => upgrades++);
      page.on("response", response => {
        if (response.url() === url + "api/v1/events" && response.ok()) {
          assert.equal(response.headers()["content-type"], "text/event-stream");
          counts.set(page, (counts.get(page) || 0) + 1);
        }
      });
      await page.goto(url);
      await fresh(page);
      return page;
    }));
    const next = await tabs[0].waitForEvent("observation", {timeout:5000});
    const {payload} = await next.waitForFrame({
      predicate: ({payload}) => JSON.parse(payload).type === "snapshot", timeout:5000,
    });
    assert.equal(JSON.parse(payload).revision, "1");
    const first = new Map(counts);
    assert.equal(await tabs[0].evaluate(async () =>
      (await fetch("/api/v1/system", {signal:AbortSignal.timeout(4000)})).status), 200);
    const deadline = performance.now() + 8000;
    while (tabs.some(page => counts.get(page) === first.get(page))) {
      assert(performance.now() < deadline, "all open views need another batch");
      await sleep(100);
    }
    assert.equal(upgrades, 0);
    await stop();
    await Promise.all(tabs.map(page => page.locator('#status[data-state="stale"]').waitFor({timeout:9000})));
    await start(t, Number(new URL(url).port));
    await Promise.all(tabs.map(fresh));
  });
