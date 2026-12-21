import { observeDashboard } from "./observations.mjs";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { EventEmitter, once } from "node:events";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { createServer } from "node:net";
import { createInterface } from "node:readline";
import test from "node:test";
import { chromium } from "playwright-core";
import { buildPath } from "./artifacts.mjs";

async function bounded(promise, label, ms = 30_000) {
  let timer;
  try {
    return await Promise.race([promise, new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error("Timed out waiting for " + label)), ms);
    })]);
  } finally {
    clearTimeout(timer);
  }
}

async function listeners(port) {
  const result = [];
  for (const file of ["/proc/net/tcp", "/proc/net/tcp6"]) {
    const table = await readFile(file, "utf8").catch(error => {
      if (error.code === "ENOENT" && file.endsWith("6")) return "";
      throw error;
    });
    for (const row of table.trim().split("\n").slice(1)) {
      const [, local, , state] = row.trim().split(/\s+/);
      const [address, hex] = local.split(":");
      if (state === "0A" && parseInt(hex, 16) === port) result.push(address);
    }
  }
  return result;
}

function launch(t, port, ram) {
  const child = spawn("moon", ["run", "tools/run.mbtx", "--", "guest", String(port), String(ram)], {
    detached: true, stdio: ["pipe", "pipe", "inherit"],
  });
  const closed = once(child, "close").catch(() => [-1]);
  const serial = createInterface({ input: child.stdout, crlfDelay: Infinity });
  const log = buildPath(`kernel/serial/guest-${ram}.log`);
  const tail = [];
  serial.on("line", line => {
    // Exclude launcher output and keep the last 512 bounded guest lines.
    if (!line || (!tail.length && !line.startsWith("Booting Linux on physical CPU"))) return;
    if (tail.length === 512) tail.shift();
    tail.push(line.slice(0, 2048));
  });
  t.after(async () => {
    try {
      if (!child.pid || child.exitCode === 0) return;
      // Only clean up the dedicated launcher group on failure.
      try { process.kill(-child.pid, "SIGKILL"); } catch (error) {
        if (error.code !== "ESRCH") throw error;
      }
      await bounded(closed, "launcher cleanup", 5000);
    } finally {
      await mkdir(buildPath("kernel/serial"), { recursive: true });
      await writeFile(log, (tail.join("\n") || "No guest boot banner received") + "\n");
      t.diagnostic("Guest serial log: " + log);
    }
  });
  child.stdin.on("error", () => serial.close());
  // Preserve consecutive messages even when the browser check is still running.
  const lines = serial[Symbol.asyncIterator]();
  async function read(pattern) {
    for (;;) {
      const { value, done } = await lines.next();
      if (done) throw new Error(`Guest exited before ${pattern} (see ${log})`);
      const match = value.match(pattern);
      if (match) return match;
    }
  }
  return {
    expect: pattern => bounded(read(pattern), `${pattern} (see ${log})`),
    send: command => child.stdin.write(command + "\n"),
    closed,
  };
}

async function exercise(t, browser, port, ram) {
  const url = "http://127.0.0.1:" + port + "/";
  const vm = launch(t, port, ram);
  const page = await browser.newPage({ locale: "zh-CN", serviceWorkers: "block" });
  t.after(() => page.close());
  page.setDefaultTimeout(20_000);
  const state = name => page.locator('#status[data-state="' + name + '"]').waitFor();
  let navigations = 0, updates = 0;
  const frames = new EventEmitter();
  let snapshot;
  page.on("framenavigated", frame => { if (frame === page.mainFrame()) navigations++; });
  await observeDashboard(page);
  page.on("observation", feed => {
    feed.on("frame", ({payload}) => {
      const frame = JSON.parse(payload);
      if (frame.type === "snapshot") {
        snapshot = frame.data;
        frames.emit("snapshot");
      }
      if (["snapshot", "update"].includes(frame.type) && frame.data["system.uptime"]) updates++;
    });
  });

  async function boot() {
    await vm.expect(/Booting Linux on physical CPU/);
    await vm.expect(/Run \/init as init process/);
    await vm.expect(/init: ready pid=1\b/);
  }

  async function service() {
    const [, pid] = await vm.expect(/init: started pid=(\d+)$/);
    await vm.expect(new RegExp("OpenLepus OS\\s+http://10\\.0\\.2\\.15:" + port + "/"));
    assert.deepEqual(await listeners(port), ["0100007F"], "Expected a single IPv4 loopback listener");
    vm.send("status");
    const [, kb, running] = await vm.expect(/init: status hostname=openlepus-virt mem_kb=(\d+) pid=(\d+)/);
    assert.equal(running, pid);
    const total = Number(kb) * 1024;
    assert(total > ram * 1024 ** 2 / 2 && total <= ram * 1024 ** 2, "Unexpected guest MemTotal");
    const response = await fetch(url + "api/v1/system", {
      headers: { Connection: "close" }, signal: AbortSignal.timeout(8000),
    });
    assert.equal(response.status, 200);
    const sample = await response.json();
    assert(sample.hostname === "openlepus-virt" && sample.memory_total_bytes === String(total),
      "Guest console and HTTP disagree");
    if (!navigations) await page.goto(url);
    // The previous page may still be showing pre-reboot readings.
    if (!snapshot) await once(frames, "snapshot", { signal: AbortSignal.timeout(20_000) });
    assert.equal(snapshot["system.hostname"], sample.hostname);
    assert.equal(snapshot["system.memory"].total_bytes, String(total));
    await state("fresh");
    assert((await page.locator("#hostname").innerText()) === "openlepus-virt");
    const memory = page.locator("#total");
    assert((await memory.getAttribute("data-bytes")) === String(total));
    assert((await memory.innerText()) === (total / 1024 ** 2).toFixed(2) + " MiB");
    const before = updates;
    const previous = await page.locator("#uptime").getAttribute("data-seconds");
    await page.waitForFunction(value =>
      Number(document.querySelector("#uptime").dataset.seconds) > Number(value), previous);
    assert(updates > before, "Expected a new uptime observation");
    assert.equal(navigations, 1, "Recovery must not reload the page");
    t.diagnostic(`Guest PID ${pid}, MemTotal ${kb} KiB, browser matched HTTP and SSE`);
    return pid;
  }

  async function stop(command, pid) {
    snapshot = undefined;
    vm.send(command);
    await vm.expect(new RegExp("init: reaped pid=" + pid + " status=143\\b"));
    if (command !== "restart") await vm.expect(new RegExp("init: " + command));
  }

  await boot();
  let pid = await service();
  if (ram === 512) {
    await stop("restart", pid);
    await state("stale");
    assert.match(await page.locator("#feedback").innerText(), /过期/);
    assert((await page.locator("#hostname").innerText()) === "openlepus-virt");
    const replacement = await service();
    assert.notEqual(replacement, pid);
    await stop("reboot", replacement);
    await boot();
    pid = await service();
  }
  await stop("poweroff", pid);
  assert.deepEqual(await bounded(vm.closed, "poweroff"), [0, null]);
  assert.deepEqual(await listeners(port), []);
}

test("ARM64 guest dashboard reflects guest RAM and survives service and guest restarts",
  { timeout: 240_000 }, async t => {
    const browser = await chromium.launch({ channel: "chrome", timeout: 30_000 });
    t.after(() => browser.close());
    // Reserve distinct ephemeral ports and release each immediately before boot.
    const reservations = [256, 512].map(ram => ({ ram, server: createServer() }));
    for (const { server } of reservations) {
      t.after(() => { if (server.listening) server.close(); });
      await once(server.listen(0, "127.0.0.1"), "listening");
    }
    for (const { ram, server } of reservations) {
      const { port } = server.address();
      await once(server.close(), "close");
      await t.test(ram + " MiB", sub => exercise(sub, browser, port, ram));
    }
  });
