import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { get } from "node:https";
import { loopbackPort } from "./loopback.mjs";
import { checkServerIdentity, connect } from "node:tls";
import { once, EventEmitter } from "node:events";
import { writeFileSync } from "node:fs";
import { lstat, mkdtemp, open, rm, writeFile } from "node:fs/promises";
import { createConnection } from "node:net";
import { buildPath } from "./artifacts.mjs";
import { initialWired } from "./wired-settings.mjs";
import { upstreamDhcp } from "./dhcp-upstream.mjs";
import { wiredIdentity } from "./bpi-r3-trace.mjs";
import { checkWiredCertificate } from "./bpi-r3-wired.mjs";

// Observe the guest leaf before sending any HTTP request or trusting a key in Chrome.
export async function guestCertificate(port, identity) {
  const socket = connect({host:"127.0.0.1", port, rejectUnauthorized:false,
    signal:AbortSignal.timeout(15000)});
  try {
    await once(socket, "secureConnect");
    const cert = socket.getPeerX509Certificate();
    checkWiredCertificate(identity, cert);
    return cert;
  } finally {
    socket.destroy();
  }
}

export async function checkTfWeb(port, identity) {
  const [, id, pin] = identity;
  const cert = await guestCertificate(port, identity);
  const response = await new Promise((resolve, reject) => {
    const req = get({host:"127.0.0.1", port, agent:false, ca:cert.toString(),
      checkServerIdentity:(_, leaf) => checkServerIdentity("10.42.0.1", leaf),
      signal:AbortSignal.timeout(15000)}, resolve);
    req.on("error", reject);
  });
  assert(response.socket.getPeerX509Certificate().raw.equals(cert.raw), "HTTPS leaf changed");
  assert.equal(response.statusCode, 200);
  assert.equal(response.headers["www-authenticate"], undefined);
  let body = "";
  for await (const chunk of response) body += chunk;
  assert.match(body, /OpenLepus/);
  return {id, pin, pem:cert.toString(), publicKey:cert.publicKey.export({format:"der", type:"spki"})};
}

export async function coldTf(t, dir) {
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port});
  try {
    return await checkTfWeb(port, router.identity);
  } finally {
    await router.stop();
  }
}

const target = process.env.OPENLEPUS_BPI_R3_TARGET;
assert(target === undefined || ["tf-local", "tf-local-native-shell", "hardware", "rescue", "tf-local-rescue", "uboot-rescue"].includes(target));
export const r3Identity = target === "hardware" ? "device-hardware" : "device";

const source = target === "tf-local-native-shell" ? "bpi-r3/tf-local-native-shell-disk/sd.img" :
  target === "tf-local" ? "bpi-r3/tf-local-disk/sd.img" :
  target === "tf-local-rescue" ? "bpi-r3/tf-local-rescue-disk/sd.img" :
  target === "uboot-rescue" ? "bpi-r3/uboot-rescue-disk/sd.img" :
  target === "rescue" ? "bpi-r3/rescue-disk/sd.img" :
  target === "hardware" ? "bpi-r3/hardware-disk/sd.img" : "bpi-r3/disk/sd.img";

// The controlled peers must address the MACs actually provisioned in this card.
export async function r3Macs(path = buildPath(source)) {
  const dir = await mkdtemp("/tmp/openlepus-r3-dtb-");
  const disk = await open(path, "r");
  try {
    const header = Buffer.alloc(8), offset = 256 * 1024 * 1024;
    assert.equal((await disk.read(header, 0, 8, offset)).bytesRead, 8);
    assert.equal(header.readUInt32BE(), 0xd00dfeed);
    const size = header.readUInt32BE(4);
    assert(size >= 40 && size <= 2 * 1024 * 1024);
    const dtb = Buffer.alloc(size);
    assert.equal((await disk.read(dtb, 0, size, offset)).bytesRead, size);
    await writeFile(dir + "/sd.dtb", dtb, {mode:0o600});
    return [0, 1].map(port => {
      const node = "/soc/ethernet@15100000/mdio-bus/switch@31/ports/port@" + port;
      const hex = execFileSync("fdtget", ["-t", "bx", dir + "/sd.dtb", node, "mac-address"], {encoding:"utf8"});
      const mac = Buffer.from(hex.trim().split(/\s+/).map(octet => Number.parseInt(octet, 16)));
      assert(mac.length === 6 && !(mac[0] & 1));
      return mac;
    });
  } finally {
    await disk.close();
    await rm(dir, {recursive:true, force:true});
  }
}

export async function hardwareGmac() {
  const dir = await mkdtemp("/tmp/openlepus-gmac-");
  const fd = await open(buildPath("bpi-r3/hardware-rescue-disk/sd.img"), "r");
  try {
    const dtb = Buffer.alloc(2 * 1024 * 1024);
    await fd.read(dtb, 0, dtb.length, 256 * 1024 * 1024);
    await writeFile(dir + "/sd.dtb", dtb);
    return execFileSync("fdtget", ["-t","bx",dir+"/sd.dtb","/soc/ethernet@15100000/mac@0","mac-address"], {encoding:"utf8"})
      .trim().split(/\s+/).map(x=>x.padStart(2,"0")).join(":");
  } finally { await fd.close(); await rm(dir, {recursive:true,force:true}); }
}

export async function checkUpdateRefusal(page) {
  // Same-origin POSTs must stop at the missing-slot guard before any operation starts.
  for (const [path, type, body] of [
    ["/api/v1/update", "application/octet-stream", "invalid"],
    ["/api/v1/update/confirm", "application/json", "{}"],
  ]) {
    const [status, operation] = await page.evaluate(async ([path, type, body]) => {
      const reply = await fetch(path, {method:"POST", headers:{"Content-Type":type}, body});
      return [reply.status, reply.headers.get("x-openlepus-operation")];
    }, [path, type, body]);
    assert.equal(status, 405, path);
    assert.equal(operation, null, path);
  }
}

// Use only private copies. A second boot in this directory sees the same card.
const cards = new Map();
export async function cardFor(dir, serialRescue = false, nativeShell = false) {
  const disk = dir + "/sd.img";
  if (!cards.has(dir)) {
    await (await open(disk, "wx", 0o600)).close();
    const image = nativeShell ? "bpi-r3/hardware-native-shell-disk/sd.img" : serialRescue ? "bpi-r3/hardware-rescue-disk/sd.img" : source;
    execFileSync("cp", ["--sparse=always", "--reflink=auto", "--", buildPath(image), disk]);
    cards.set(dir, (await lstat(disk)).ino);
  }
  const file = await lstat(disk);
  assert(file.isFile() && file.nlink === 1 && file.ino === cards.get(dir));
  return disk;
}

// Observe serial and BROM messages. Interactive sessions are never retained.
function consoleDriver(t, vm, rescue, serialRescue) {
  const events = new EventEmitter();
  const started = performance.now();
  const mark = name => t.diagnostic("BPI-R3 " + name + " " + Math.round(performance.now() - started) + " ms");
  let log = "", history = "", ended = false, failure;
  const logDir = serialRescue ? undefined : process.env.OPENLEPUS_BPI_R3_LOG_DIR;
  if (logDir) t.after(() => writeFileSync(logDir + "/serial-" + vm.pid + ".log", history, {mode:0o600, flag:"wx"}));
  const supervised = new Set();
  const expectedExits = new Set();
  let managerPid;
  function healthy() {
    if (failure) {
      vm.kill("SIGTERM");
      throw Error("BPI-R3 " + failure);
    }
  }
  for (const stream of [vm.stdout, vm.stderr]) {
    let partial = "";
    stream.setEncoding("utf8");
    stream.on("data", chunk => {
      // Latch failures independently of prompt consumption and keep checking
      // after readiness. A trial can restart the proxy but neither PID 1 child.
      const text = partial + chunk;
      failure ??= text.match(/Kernel panic|init: fatal|Failed to execute \/init|Unknown command|Wrong Ramdisk|BROM: (?:missing|invalid)/)?.[0];
      if (!rescue) failure ??= text.match(/Bad Linux ARM64/)?.[0];
      // A stream can accept connections even if the switch has no matching port.
      failure ??= text.match(/netdev (?:wan|lan[1-3]?) has no peer/)?.[0];
      failure ??= text.match(/OpenLepus Rescue: fatal error/)?.[0];
      const lines = text.split("\n");
      partial = lines.pop().slice(-512);
      for (const line of lines) {
        const child = line.match(/init: (owner|started|reaped) pid=(\d+)/);
        if (!child) continue;
        if (child[1] === "started") managerPid = child[2];
        if (child[1] !== "reaped") supervised.add(child[2]);
        else if (supervised.delete(child[2]) && !expectedExits.delete(child[2])) {
          failure ??= "supervised process exited: " + line.trim();
        }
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
  async function rejectOutput(pattern, duration) {
    const signal = AbortSignal.timeout(duration);
    for (;;) {
      healthy();
      assert(!pattern.test(log), "unexpected UART output");
      assert(!ended, "guest exited while checking UART output");
      if (signal.aborted) return;
      await once(events, "change", {signal}).catch(error => {
        if (!signal.aborted) throw error;
      });
    }
  }
  return {
    mark, expect, healthy, rejectOutput, pendingOutput: () => log,
    manager: () => managerPid,
    expectExit: pid => expectedExits.add(pid),
  };
}

export async function bootR3(t, dir, {
  wan = false, port, rescue = false, serialRescue = false, nativeShell = false,
  allowReboot = false, serialInput = false, faultReady = false,
  prepareDisk, staticWan = false, wanDhcp = false, echoPeer = false,
  manualRescue = false,
} = {}) {
  assert(!manualRescue || (rescue && serialInput));
  assert(!rescue || (!serialRescue && ["rescue", "tf-local-rescue", "uboot-rescue"].includes(target) &&
    !wan && (port !== undefined || target === "uboot-rescue")));
  const disk = await cardFor(dir, serialRescue, nativeShell);
  if (prepareDisk) await prepareDisk(disk);
  // The forwarding comparison deliberately retains its static upstream.
  if (staticWan && target === "hardware") {
    const state = dir + "/seed.ext4", settings = dir + "/settings";
    await writeFile(settings, JSON.stringify(initialWired), {mode:0o600});
    execFileSync("dd", ["if="+disk,"of="+state,"bs=1M","skip=512","count=32","status=none"]);
    execFileSync("debugfs", ["-w","-R","write "+settings+" settings",state], {stdio:"ignore"});
    execFileSync("dd", ["if="+state,"of="+disk,"bs=1M","seek=512","conv=notrunc","status=none"]);
  }
  const stream = name => "stream,id=" + name + ",server=on,addr.type=unix,addr.path=" + dir + "/" + name;
  const spare = wan ? ["lan1", "lan2", "lan3"] : [];
  const machine = "mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=" +
    (wan ? ["wan", "lan", ...spare].join(":") : wanDhcp ? "wan:lan:-:-:-" : "-:lan:-:-:-");
  const args = ["-machine", machine, "-m", "2048", "-smp", "4", ...(allowReboot ? [] : ["-no-reboot"]), "-nodefaults",
    "-no-user-config", "-display", "none", "-serial", "stdio", "-monitor", "none", "-nic", "none",
    "-drive", "if=sd,format=raw,file=" + disk];
  if (wan) {
    for (const name of ["wan", ...spare]) args.push("-netdev", stream(name));
  }
  if (wanDhcp) args.push("-netdev", stream("wan"));
  if (port === undefined) args.push("-netdev", stream("lan"));
  else {
    assert(Number.isSafeInteger(port) && port > 0 && port < 65536);
    const network = rescue ? "net=10.0.2.0/24" : "net=10.42.0.0/24";
    const destination = rescue ? "10.0.2.15:80" : "10.42.0.1:443";
    args.push("-netdev", "user,id=lan,restrict=on," + network + ",hostfwd=tcp:127.0.0.1:" + port + "-" + destination);
  }
  const vm = spawn(buildPath("bpi-r3/qemu/qemu-system-aarch64"), args, {
    stdio:[serialRescue || serialInput ? "pipe" : "ignore", "pipe", "pipe"],
  });
  const closed = once(vm, "close");
  const {expect, mark, healthy, rejectOutput, manager, expectExit, pendingOutput} = consoleDriver(t, vm, rescue, serialRescue || serialInput);
  async function stop() {
    if (vm.killed) return closed;
    const running = vm.kill("SIGTERM");
    await closed;
    healthy();
    assert(running, "BPI-R3 exited before the test stopped it");
  }
  t.after(stop);
  await expect([/BROM: SD boot/, /BL2: .*mt7986-sdmmc-ddr4/, /Detected DRAM size: 2048MB/,
    /BL31: v/, /Model: BananaPi BPi-R3/]);
  if (manualRescue) {
    await expect(/Web Rescue \(read only\)/, 30000);
    vm.stdin.write("\x1b[B\r");
    await expect(/OpenLepus: manual SD Rescue/, 10000);
  }
  await expect(/mmc0 is current device/);
  mark("SD and U-Boot");
  if (rescue) {
    if (manualRescue) mark("manual Rescue selection");
    else {
      await expect([/Bad Linux ARM64/, /OpenLepus: automatic SD Rescue/]);
      mark("automatic Rescue fallback");
    }
    if (target === "uboot-rescue") {
      await expect(/## Starting application at 0x60000000/);
      await expect(/OpenLepus Rescue: U-Boot \+ lwIP listening 10\.0\.2\.15:80/);
    } else {
      await expect(/OpenLepus Rescue: SNP \+ lwIP listening 10\.0\.2\.15:80/);
    }
    mark("Rescue HTTP listener");
    return {stop, expect, mark, ...(serialInput && {send: line => vm.stdin.write(line)})};
  }
  await expect([/Starting kernel/, /Machine model: Bananapi BPI-R3/, /GICv3: 256 SPIs/,
    /Brought up 1 node, 4 CPUs/, /init: ready pid=1/]);
  mark("Linux and PID 1");
  const identity = ["tf-local","tf-local-native-shell","tf-local-rescue"].includes(target) ?
    await expect(wiredIdentity) : undefined;
  const ready = [/BPI-R3 microSD state and switch ports ready/, /routing ready wan=wan lan=lan0/];
  if (faultReady) ready.push(/FAULT-INJECT ARMED/);
  await expect(ready);
  mark("wired network");
  const upstream = wanDhcp ? await upstreamDhcp(t, dir + "/wan", {echo:echoPeer}) : undefined;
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
  if (serialRescue || serialInput) {
    const send = line => vm.stdin.write(line + "\r");
    return {stop, expect, mark, identity, send, manager, expectExit, rejectOutput, pendingOutput, upstream};
  }
  return {stop, expect, mark, identity};
}

// PID 1 can announce a replacement before it has attached the terminal.
export async function enterDemoShell(vm) {
  const wake = setInterval(() => vm.send(""), 500);
  try {
    vm.send("");
    const [output] = await vm.expect(/^[\s\S]*?lepus> /, 15000);
    assert.doesNotMatch(output, /login: |Password: /);
  } finally {
    clearInterval(wake);
  }
}
