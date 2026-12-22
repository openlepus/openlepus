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

  // Inject faults at the fetch boundary. Healthy batches still come from the
  // real loopback service and use the production decoder and reconnect clock.
  await page.addInitScript(() => {
    const fetch = window.fetch.bind(window);
    const probe = window.probe = {
      mode: performance.getEntriesByType("navigation")[0]?.type === "reload" ? "live" : "initial",
      requests: [], active: 0, peak: 0,
    };
    window.fetch = (path, options) => {
      if (path !== "/api/v1/events") return fetch(path, options);
      probe.requests.push(JSON.parse(options.body));
      probe.peak = Math.max(probe.peak, ++probe.active);
      const healthy = probe.mode === "live";
      options.signal.addEventListener("abort", () => {
        probe.active--;
        if (healthy) probe.lastBatch = performance.now();
      }, {once:true});
      if (probe.mode === "live") return fetch(path, options);
      const stream = new ReadableStream({
        start(controller) {
          const send = text => controller.enqueue(new TextEncoder().encode(text));
          options.signal.addEventListener("abort", () => controller.error(options.signal.reason), {once:true});
          if (probe.mode === "initial") {
            send('data: {"type":"unavailable"}\n\n');
            probe.resume = () => {
              send("event: batch-end\ndata: next\n\n");
              controller.close();
            };
          } else if (probe.mode === "invalid") {
            send('data: {"type":"snapshot","revision":"1","data":{"system.hostname":"bad","system.uptime":"1_0"}}\n\n');
          } else {
            probe.stalled = true;
          }
        },
      });
      return Promise.resolve(new Response(stream, {headers: {"Content-Type": "text/event-stream"}}));
    };
  });
  const mode = name => page.evaluate(name => {
    window.probe.mode = name;
    if (name === "live") {
      window.probe.resume?.();
      delete window.probe.resume;
    }
  }, name);
  const checkSelections = async () => {
    const {requests, peak} = await page.evaluate(() => ({
      requests: window.probe.requests, peak: window.probe.peak,
    }));
    assert.equal(peak, 1, "Overlapping observations");
    assert(requests.length > 0);
    for (const selection of requests) {
      assert.deepEqual(Object.keys(selection), ["topics"]);
      assert.deepEqual(selection.topics.sort(), ["system.hostname", "system.memory", "system.uptime"]);
    }
    return requests.length;
  };

  // Exercise the clipboard boundary without writing to the host clipboard.
  await page.addInitScript(() => {
    Object.defineProperty(navigator, "clipboard", { value: {
      async writeText(value) {
        if (value !== document.querySelector("#hostname").textContent) throw Error();
      },
    } });
  });
  await page.goto(url);
  await state("unavailable");
  assert.match(await page.locator("#feedback").textContent(), /不可用/);
  assert(!(await readings()).total, "Unavailable readings must not become zero");
  for (const id of ["hostname", "uptime", "total", "available"]) {
    assert((await page.locator("#" + id).innerText()) === "—", "Expected an empty reading");
  }
  assert(await page.locator("#copy").isDisabled());
  await mode("live");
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
  const firstCount = await checkSelections();
  await page.waitForFunction(previous =>
    Number(document.querySelector("#uptime").dataset.seconds) > Number(previous), first.uptime);
  assert(await checkSelections() > firstCount, "Expected another observation batch");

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
  await checkSelections();

  t.diagnostic("Checking malformed readings");
  await mode("invalid");
  const beforeInvalid = await readings();
  await state("stale", 2500);
  assert.match(await page.locator("#feedback").textContent(), /过期/);
  assert(JSON.stringify(beforeInvalid) === JSON.stringify(await readings()),
    "Invalid update changed the displayed readings");
  await mode("live");
  await state("fresh");

  t.diagnostic("Checking silence timeout and resubscription");
  await mode("silent");
  const last = await readings();
  await state("stale");
  assert(await page.evaluate(() => window.probe.stalled &&
    performance.now() - window.probe.lastBatch >= 4500), "Connection failed before the silence timeout");
  assert(JSON.stringify(last) === JSON.stringify(await readings()), "Last valid sample was lost");
  const attempts = await checkSelections();
  await mode("live");
  await state("fresh");
  assert(await checkSelections() > attempts, "Timeout should replace the stalled observation");

  t.diagnostic("Checking same-port restart and offline reload");
  const prior = await checkSelections();
  const beforeStop = await readings();
  await stop();
  await state("stale", 2500);
  const beforeRestart = await readings();
  assert(JSON.stringify(beforeStop) === JSON.stringify(beforeRestart), "Disconnect lost the last sample");
  await sleep(1100);
  await start(t, Number(new URL(url).port));
  await state("fresh");
  assert(await checkSelections() > prior, "Restart should open a new observation");
  assert(BigInt((await readings()).uptime) > BigInt(beforeRestart.uptime),
    "Restart should replace stale data with a later sample");
  assert.equal(navigations, 1, "Recovery should not require navigation");
  await page.reload();
  await state("fresh");
  assert.equal(await page.locator("html").getAttribute("data-theme"), "dark");
  await checkSelections();
  assert.equal(statusRequests, 0, "Browser requested the HTTP status API");
  assert(!external, "Dashboard attempted to load a non-loopback resource");
  assert(!pageError, "Browser execution failed");
});

// A static document gives two independent readers the same origin without a UI.
test("observation batches isolate readers and reject invalid selections", async t => {
  const {url, stop} = await start(t, 0);
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  const page = await browser.newPage();
  await page.goto(url + "style.css");
  const request = topics => page.evaluate(async topics => {
    const response = await fetch("/api/v1/events", {
      method: "POST", headers: {"Content-Type": "application/json"},
      body: JSON.stringify({topics}), signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) return [response.status, response.headers.get("X-OpenLepus-Code")];
    const body = await response.text();
    const snapshot = JSON.parse(body.split("\n\n")[0].slice(5));
    // Never print host readings in test output.
    return [response.headers.get("Content-Type"), snapshot.type, snapshot.revision,
      Object.keys(snapshot.data), body.endsWith("event: batch-end\ndata: next\n\n")];
  }, topics);
  const expected = topic => ["text/event-stream", "snapshot", "1", [topic], true];
  const host = "system.hostname", uptime = "system.uptime";
  assert.deepEqual(await Promise.all([request([host]), request([uptime])]),
    [expected(host), expected(uptime)]);
  assert.deepEqual(await request([host, "unknown"]), [400, "invalid_selection"]);
  assert.deepEqual(await request([uptime]), expected(uptime));
  for (const origin of [undefined, "http://localhost:1"]) {
    const response = await fetch(url + "api/v1/events", {
      method: "POST", headers: {"Content-Type": "application/json", ...(origin && {Origin:origin})},
      body: JSON.stringify({topics:[host]}),
    });
    assert.equal(response.status, 403);
  }
  await stop();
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
  for (const [page, lang, warning] of [
    [en, "en", /unsaved edits and chart history.*countdown continues/],
    [zh, "zh-CN", /未保存的输入.*图表历史.*倒计时会继续/],
  ]) {
    const button = page.locator("#language");
    const dialog = page.locator("#language-dialog");
    for (const colorScheme of ["light", "dark"]) {
      await page.emulateMedia({colorScheme});
      await page.locator(`html[data-theme="${colorScheme}"]`).waitFor();
      for (const width of [320, 390, 800, 1280]) {
        await page.setViewportSize({width, height:844});
        await button.press("Enter");
        await dialog.waitFor();
        assert.match(await dialog.textContent(), warning);
        assert(await dialog.evaluate(d => d.scrollWidth <= d.clientWidth));
        assert(await dialog.getByRole("button").first().evaluate(b => b === document.activeElement));
        await page.keyboard.press(width === 320 ? "Escape" : "Enter");
        await dialog.waitFor({state:"hidden"});
        assert(await button.evaluate(b => b === document.activeElement));
      }
    }
    assert(!(await page.context().cookies()).some(c => c.name === "openlepus_lang"));
    await fresh(page, lang);
    await button.click();
    await page.locator("#language-apply").click();
    await fresh(page, lang === "en" ? "zh-CN" : "en");
  }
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
    const tabs = await Promise.all(Array.from({length:8}, async () => {
      const page = await context.newPage();
      await observeDashboard(page);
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
    await stop();
    await Promise.all(tabs.map(page => page.locator('#status[data-state="stale"]').waitFor({timeout:9000})));
    await start(t, Number(new URL(url).port));
    await Promise.all(tabs.map(fresh));
  });
