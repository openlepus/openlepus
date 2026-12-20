import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { once, EventEmitter } from "node:events";
import { writeFileSync } from "node:fs";
import { lstat, open, readFile } from "node:fs/promises";
import { buildPath } from "./artifacts.mjs";
import { checkDevicePrograms } from "./device-archive.mjs";

async function watchdogCard(dir) {
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, undefined);
  const filename = buildPath("device-watchdog", "boot.cpio");
  const archive = await readFile(filename);
  await checkDevicePrograms(dir, archive, "watchdog-init");
  assert(!archive.includes(await readFile(buildPath("aarch64/device-init"))));
  const disk = dir + "/sd.img";
  await (await open(disk, "wx", 0o600)).close();
  execFileSync("cp", ["--sparse=always", "--reflink=auto", "--", buildPath("bpi-r3/watchdog-disk/sd.img"), disk]);
  const file = await lstat(disk);
  assert(file.isFile() && file.nlink === 1);
  return disk;
}

// Observe serial and BROM messages without publishing the private console.
function consoleDriver(t, vm) {
  const events = new EventEmitter();
  const started = performance.now();
  const mark = name => t.diagnostic("BPI-R3 " + name + " " + Math.round(performance.now() - started) + " ms");
  let log = "", history = "", ended = false, failure;
  const logDir = process.env.OPENLEPUS_BPI_R3_LOG_DIR;
  if (logDir) t.after(() => writeFileSync(logDir + "/serial-" + vm.pid + ".log", history, {mode:0o600, flag:"wx"}));
  const supervised = new Set();
  let faults = 0, resets = 0, boots = 0;
  function inject(command) {
    healthy();
    assert.equal(faults, resets);
    faults++;
    vm.stdin.write(command + "\n");
  }
  function healthy() {
    if (failure) throw Error("BPI-R3 " + failure);
  }
  for (const stream of [vm.stdout, vm.stderr]) {
    let partial = "";
    stream.setEncoding("utf8");
    stream.on("data", chunk => {
      // Latch failures independently of prompt consumption and keep checking
      // after readiness. A trial can restart the proxy but neither PID 1 child.
      const text = partial + chunk;
      failure ??= text.match(/Kernel panic|init: fatal|Failed to execute \/init|Unknown command|Bad Linux ARM64|Wrong Ramdisk|BROM: (?:missing|invalid)/)?.[0];
      failure ??= text.match(/watchdog0: pretimeout event|mtk-toprgu: software reset/)?.[0];
      failure ??= text.match(/init: watchdog (?:unavailable|could not disarm|keepalive failed)|watchdog lab: cannot start/)?.[0];
      // A stream can accept connections even if the switch has no matching port.
      failure ??= text.match(/netdev (?:wan|lan[1-3]?) has no peer/)?.[0];
      const lines = text.split("\n");
      partial = lines.pop().slice(-512);
      for (const line of lines) {
        if (line.includes("mtk-toprgu: watchdog timeout") && ++resets !== faults) {
          failure ??= "unexpected hardware watchdog reset";
        }
        if (line.includes("BROM: SD boot")) {
          if (++boots !== resets + 1) failure ??= "unexpected SD boot";
          supervised.clear();
        }
        const child = line.match(/init: (owner|started|reaped) pid=(\d+)/);
        if (!child) continue;
        if (child[1] !== "reaped") supervised.add(child[2]);
        else if (supervised.has(child[2])) failure ??= "supervised process exited: " + line.trim();
      }
      log = (log + chunk).slice(-131072);
      if (logDir) history = (history + chunk).slice(-131072);
      events.emit("change");
    });
  }
  vm.once("close", () => { ended = true; events.emit("change"); });
  async function expect(patterns, timeout = 90000) {
    const checks = Array.isArray(patterns) ? patterns : [patterns];
    const signal = AbortSignal.timeout(timeout);
    for (;;) {
      healthy();
      const matches = checks.map(p => log.match(p));
      if (matches.every(Boolean)) {
        log = log.slice(Math.max(...matches.map(m => m.index + m[0].length)));
        return Array.isArray(patterns) ? matches : matches[0];
      }
      if (ended || signal.aborted) {
        const reason = ended ? "guest exited" : "timeout";
        const missing = checks.filter((p, i) => !matches[i]);
        throw Error("BPI-R3 " + reason + " waiting for " + missing.join(", "));
      }
      await once(events, "change", {signal}).catch(error => {
        if (!signal.aborted) throw error;
      });
    }
  }
  return {mark, expect, healthy, inject};
}

export async function bootWatchdog(t, dir) {
  const disk = await watchdogCard(dir);
  const machine = "mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=-:lan:-:-:-";
  const args = ["-machine", machine, "-m", "2048", "-smp", "4", "-nodefaults",
    "-no-user-config", "-display", "none", "-serial", "stdio", "-monitor", "none", "-nic", "none",
    "-drive", "if=sd,format=raw,file=" + disk, "-d", "guest_errors", "-qmp", "unix:" + dir + "/qmp,server=on,wait=off",
    "-netdev", "stream,id=lan,server=on,addr.type=unix,addr.path=" + dir + "/lan"];
  const vm = spawn(buildPath("bpi-r3/qemu/qemu-system-aarch64"), args, {stdio:"pipe"});
  const closed = once(vm, "close");
  const {expect, mark, healthy, inject} = consoleDriver(t, vm);
  async function stop() {
    if (vm.killed) return closed;
    const running = vm.kill("SIGTERM");
    await closed;
    healthy();
    assert(running, "BPI-R3 exited before the test stopped it");
  }
  t.after(stop);
  async function ready() {
    await expect([/BROM: SD boot/, /BL2: .*mt7986-sdmmc-ddr4/, /Detected DRAM size: 2048MB/,
      /BL31: v/, /Model: BananaPi BPi-R3/, /mmc0 is current device/]);
    mark("SD and U-Boot");
    await expect([/Starting kernel/, /Machine model: Bananapi BPI-R3/, /GICv3: 256 SPIs/,
      /Brought up 1 node, 4 CPUs/, /init: ready pid=1/,
      /init: watchdog mtk-wdt single-stage timeout=30s interval=5s/]);
    mark("Linux and PID 1");
    await expect([/BPI-R3 microSD state and switch ports ready/, /routing ready wan=wan lan=lan0/]);
    mark("wired network");
  }
  await ready();
  return {stop, expect, mark, inject, ready};
}
