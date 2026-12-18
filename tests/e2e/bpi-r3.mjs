import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { once, EventEmitter } from "node:events";
import { lstat, open } from "node:fs/promises";
import { createConnection } from "node:net";
import { buildPath } from "./artifacts.mjs";

// Use only private copies. A second boot in this directory sees the same card.
const cards = new Map();
async function cardFor(dir) {
  const disk = dir + "/sd.img";
  if (!cards.has(dir)) {
    await (await open(disk, "wx", 0o600)).close();
    execFileSync("cp", ["--sparse=always", "--reflink=auto", "--", buildPath("bpi-r3/disk/sd.img"), disk]);
    cards.set(dir, (await lstat(disk)).ino);
  }
  const file = await lstat(disk);
  assert(file.isFile() && file.nlink === 1 && file.ino === cards.get(dir));
  return disk;
}

// Observe serial and BROM messages without sending input or publishing the private console.
function consoleDriver(t, vm) {
  const events = new EventEmitter();
  const started = performance.now();
  const mark = name => t.diagnostic("BPI-R3 " + name + " " + Math.round(performance.now() - started) + " ms");
  let log = "", ended = false, failure;
  const supervised = new Set();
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
      // A stream can accept connections even if the switch has no matching port.
      failure ??= text.match(/netdev (?:wan|lan[1-3]?) has no peer/)?.[0];
      const lines = text.split("\n");
      partial = lines.pop().slice(-512);
      for (const line of lines) {
        const child = line.match(/init: (owner|started|reaped) pid=(\d+)/);
        if (!child) continue;
        if (child[1] !== "reaped") supervised.add(child[2]);
        else if (supervised.has(child[2])) failure ??= "supervised process exited";
      }
      log = (log + chunk).slice(-131072);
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
  return {mark, expect, healthy};
}

export async function bootR3(t, dir, {wan = false, port} = {}) {
  const disk = await cardFor(dir);
  const stream = name => "stream,id=" + name + ",server=on,addr.type=unix,addr.path=" + dir + "/" + name;
  const spare = wan ? ["lan1", "lan2", "lan3"] : [];
  const machine = "mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=" +
    (wan ? ["wan", "lan", ...spare].join(":") : "-:lan:-:-:-");
  const args = ["-machine", machine, "-m", "2048", "-smp", "4", "-no-reboot", "-nodefaults",
    "-no-user-config", "-display", "none", "-serial", "stdio", "-monitor", "none", "-nic", "none",
    "-drive", "if=sd,format=raw,file=" + disk];
  if (wan) {
    for (const name of ["wan", ...spare]) args.push("-netdev", stream(name));
  }
  if (port === undefined) args.push("-netdev", stream("lan"));
  else {
    assert(Number.isSafeInteger(port) && port > 0 && port < 65536);
    args.push("-netdev", "user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:" + port + "-10.42.0.1:443");
  }
  const vm = spawn(buildPath("bpi-r3/qemu/qemu-system-aarch64"), args, {
    stdio:["ignore", "pipe", "pipe"],
  });
  const closed = once(vm, "close");
  const {expect, mark, healthy} = consoleDriver(t, vm);
  async function stop() {
    if (vm.killed) return closed;
    const running = vm.kill("SIGTERM");
    await closed;
    healthy();
    assert(running, "BPI-R3 exited before the test stopped it");
  }
  t.after(stop);
  await expect([/BROM: SD boot/, /BL2: .*mt7986-sdmmc-ddr4/, /Detected DRAM size: 2048MB/,
    /BL31: v/, /Model: BananaPi BPi-R3/, /mmc0 is current device/]);
  mark("SD and U-Boot");
  await expect([/Starting kernel/, /Machine model: Bananapi BPI-R3/, /GICv3: 256 SPIs/,
    /Brought up 1 node, 4 CPUs/, /init: ready pid=1/]);
  mark("Linux and PID 1");
  await expect([/BPI-R3 microSD state and switch ports ready/, /routing ready wan=wan lan=lan0/]);
  mark("wired network");
  // WAN and LAN0 exchange packets in the lab. Check the other three
  // backends separately without assuming the guest forwards their traffic.
  for (const name of spare) {
    const socket = createConnection({path:dir + "/" + name});
    try {
      await once(socket, "connect", {signal:AbortSignal.timeout(5000)});
    } finally {
      socket.destroy();
    }
  }
  if (wan) mark("LAN1–LAN3 attached");
  return {stop, expect, mark};
}
