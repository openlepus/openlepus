// Drive the real HTTPS manager with no browser or feed subscribers.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { once } from "node:events";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { request } from "node:https";
import { createInterface } from "node:readline";
import { setTimeout as sleep } from "node:timers/promises";
import { buildPath } from "../e2e/artifacts.mjs";
import { loopbackPort } from "../e2e/loopback.mjs";
import { summary } from "./summary.mjs";

process.umask(0o077);
const [mode, label, order = "ABBAAB", windowSec = "60", count = "20", cpu = "1"] = process.argv.slice(2);
assert(["plain", "counted"].includes(mode) && label && /^[a-zA-Z0-9_-]+$/.test(label));
assert(/^[AB]{1,20}$/.test(order) && ["1", "2"].includes(cpu));
assert(Number.isInteger(+count) && +count >= 1 && +count <= 100);
assert(Number.isInteger(+windowSec) && +windowSec >= 1 && +windowSec <= 300);
const base = "tests/service-bench/_build";
const out = base + "/" + mode;
const results = out + "/" + label;
const read = readFileSync;
const sha = data => createHash("sha256").update(data).digest("hex");
const artifact = data => ({bytes: data.length, sha256: sha(data)});
const disk = base + "/blank.ext4", kernel = buildPath("kernel/out/arch/arm64/boot/Image");
const wired = name => read(buildPath("wired", name));
const identity = {
  ca: wired("server.crt"),
  auth: "admin:" + wired("password").toString().trim()
};
const root = read(out + "/root.cpio"), overlay = read(out + "/observer.cpio");

// A public newc archive ends before the separate device identity.
function manifest(bytes) {
  const entries = [];
  for (let p = 0; p < bytes.length;) {
    assert.equal(bytes.toString("ascii", p, p + 6), "070701");
    const field = i => parseInt(bytes.toString("ascii", p + 6 + 8 * i, p + 14 + 8 * i), 16);
    const size = field(6), namesize = field(11);
    const path = bytes.toString("utf8", p + 110, p + 109 + namesize);
    if (path === "TRAILER!!!") return entries;
    assert(!/(^|\/)admin\.(key|users|crt)$/.test(path));
    const start = (p + 110 + namesize + 3) & ~3;
    assert(start + size <= bytes.length);
    entries.push({
      path,
      mode: field(1).toString(8),
      uid: field(2),
      gid: field(3),
      ...artifact(bytes.subarray(start, start + size))
    });
    p = (start + size + 3) & ~3;
  }
  throw Error("incomplete root archive");
}

const original = wired("router.cpio"), files = manifest(root), originalFiles = manifest(original);
const unchanged = entries => entries.filter(e => e.path !== "network");
assert.deepEqual(unchanged(files), unchanged(originalFiles));
const owner = entries => entries.find(e => e.path === "network").sha256;
assert.equal(owner(files) === owner(originalFiles), mode === "plain");
assert.equal(
    files.find(e => e.path === "usr/sbin/dnsmasq").sha256, sha(read(buildPath("lab/usr/sbin/dnsmasq"))));
const [, digest, provider] =
    read("platform/linux/lab.sha256", "utf8").match(/^([a-f0-9]{64})  (dnsmasq-.*\.apk)$/m);
assert.equal(sha(read(buildPath("apk", provider))), digest);
const metadata = {
  mode,
  order,
  windowSec: +windowSec,
  confirmations: +count,
  cpu: "cortex-a57",
  cpus: +cpu,
  ramMiB: 256,
  machine: "virt,accel=tcg",
  provider,
  emulator: execFileSync("qemu-system-aarch64", ["--version"], {encoding: "utf8"}).split("\n")[0],
  revision: execFileSync("git", ["rev-parse", "HEAD"], {encoding: "utf8"}).trim(),
  image: {
    kernel: artifact(read(kernel)),
    kernelConfig: artifact(read(buildPath("kernel/out/.config"))),
    disk: artifact(read(disk)),
    original: artifact(original),
    owner: owner(originalFiles),
    measured: artifact(root),
    probe: manifest(overlay).find(e => e.path === "x3"),
    observer: artifact(overlay)
  },
  files,
};
const plan = {
  wan_mode: "Static",
  wan: "192.0.2.2",
  wan_prefix: 24,
  gateway: "192.0.2.1",
  resolver: "192.0.2.1",
  lan: "10.42.0.1",
  lan_prefix: 24,
  first: "10.42.0.100",
  last: "10.42.0.150",
  allow_http: true
};

async function boot(profile, dir) {
  const port = await loopbackPort();
  const args = [
    "-machine", metadata.machine, "-cpu", metadata.cpu, "-smp", cpu, "-m", "256M",
    "-nodefaults", "-no-user-config", "-no-reboot", "-display", "none", "-monitor", "none",
    "-serial", "stdio", "-device", "virtio-rng-device",
    "-kernel", kernel, "-initrd", dir + "/guest.cpio",
    "-append",
    "console=ttyAMA0 rdinit=/x3 quiet OPENLEPUS_ROLE=router OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0" +
        " mac80211_hwsim.radios=0 X3_WINDOW=" + windowSec + " OPENLEPUS_SERVICES=" + profile,
    "-netdev", "stream,id=wan,server=on,addr.type=unix,addr.path=" + dir + "/wan",
    "-device", "virtio-net-device,netdev=wan,mac=52:54:00:00:11:01",
    "-netdev", "user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:" + port + "-10.42.0.1:443",
    "-device", "virtio-net-device,netdev=lan,mac=52:54:00:00:12:01",
    "-drive", "file=" + disk + ",format=raw,if=none,id=state,snapshot=on",
    "-device", "virtio-blk-device,drive=state"
  ];
  const vm = spawn(
      "qemu-system-aarch64", args,
      {stdio: ["ignore", "pipe", "inherit"], env: {...process.env, TMPDIR: dir}});
  const exit = once(vm, "exit");
  const serial = createInterface({input: vm.stdout})[Symbol.asyncIterator]();
  const frames = [], samples = [], loops = [];
  async function readUntil(kind, timeout) {
    const timer = setTimeout(() => vm.kill("SIGTERM"), timeout);
    try {
      for (;;) {
        const {value: line, done} = await serial.next();
        assert(!done, "guest closed waiting for " + kind);
        if (!line.startsWith("X3 ")) continue;
        const [, type, ...args] = line.split(" ");
        if (type === "error") throw Error("observer " + args.join(" "));
        if (type === "loop") {
          loops.push(args.map(Number));
          continue;
        }
        if (type === "mem" || type === "proc" || type === "file" || type === "sys") {
          const i = Number(args.shift());
          const frame = frames[i] ??= {processes: [], files: {}};
          if (type === "mem") {
            const [at_us, total_kib, available_kib, cached_kib] = args.map(Number);
            frame.mem = {at_us, total_kib, available_kib, cached_kib, used_kib: total_kib - available_kib};
          } else if (type === "sys") {
            const [at_us, busy, idle, io, created, hz] = args.map(Number);
            frame.sys = {at_us, busy, idle, io, created, hz};
          } else if (type === "proc") {
            const exe = args[2];
            const [pid, born, , rss_kib, hwm_kib, pss_kib, ticks, main_vcs, threads, flags, last, argv_bytes] =
                args.map(Number);
            frame.processes.push({
              pid, born, exe, rss_kib, hwm_kib, pss_kib, ticks, main_vcs, threads, flags, last, argv_bytes
            });
          } else
            frame.files[args[0]] = Number(args[1]);
          continue;
        }
        assert.equal(type, kind);
        return args;
      }
    } finally {
      clearTimeout(timer);
    }
  }
  async function post(path, body) {
    const data = JSON.stringify(body), t = performance.now();
    await new Promise((ok, bad) => {
      const req = request({
        ...identity,
        hostname: "127.0.0.1",
        port,
        agent: false,
        method: "POST",
        path: "/api/v1/" + path,
        signal: AbortSignal.timeout(8000),
        headers: {
          Origin: "https://127.0.0.1:" + port,
          "Content-Type": "application/json",
          "Content-Length": Buffer.byteLength(data)
        }
      }, res => {
        res.resume();
        res.on("end", () => res.statusCode === 202 ? ok() : bad(Error(path + " HTTP " + res.statusCode)));
        res.on("error", bad);
      });
      req.on("error", bad);
      req.end(data);
    });
    return performance.now() - t;
  }
  function verify(i, expected = "10.42.0.150") {
    const f = frames[i],
          services = f.processes.filter(
              p => ["/init", "/network", "/router", "/usr/sbin/nginx", "/usr/sbin/dnsmasq"].includes(p.exe));
    const roles = services.filter(p => p.exe === "/usr/sbin/dnsmasq").map(p => p.flags).sort();
    // DHCP range = 1, DNS record = 2, --port=0 disables DNS = 4.
    assert.deepEqual(
        roles, profile === "combined" ? [3] : [2, 5], "provider roles do not match selected profile");
    assert.equal("10.42.0." + services.find(p => p.flags & 1).last, expected);
    for (const exe of ["/init", "/network", "/router"])
      assert.equal(services.filter(p => p.exe === exe).length, 1);
    assert.equal(services.filter(p => p.exe === "/usr/sbin/nginx").length, 2);
    assert(services.every(p => p.pss_kib >= 0 && p.main_vcs >= 0 && p.argv_bytes > 0));
    f.servicePssKiB = services.reduce((a, p) => a + p.pss_kib, 0);
    f.serviceCount = services.length;
    assert(f.mem.available_kib > 0 && f.sys.hz > 0);
  }
  async function active(expected, wait) {
    const [seq, at, read, dns, ...record] = await readUntil("active", wait);
    verify(+seq, expected.last);
    const state = JSON.parse(record.join(" "));
    assert.deepEqual(state.settings, expected);
    return {state, seq: +seq, active_us: +at, read_us: +read, dns_us: +dns};
  }
  async function submit(path, body, expected) {
    const https_ms = await post(path, body);
    const kind = path === "config" ? "trial" : "confirm";
    const [a, t, b1] = await readUntil(kind, 4000);
    const [b, u, b2] = await readUntil(kind, 4000);
    assert.equal(a, "submit");
    assert.equal(b, "open");
    const value = await active(expected, 10000);
    const {state, ...timing} = value;
    assert(
        +t <= +u && +u <= value.active_us && value.active_us <= value.read_us &&
        value.read_us <= value.dns_us);
    samples.push({kind, https_ms, submit_us: +t, open_us: +u, coalesced: b1 === b2, ...timing});
    return state;
  }

  try {
    await readUntil("go", 30000 + 1000 * Number(windowSec));
    verify(0);
    verify(1);
    assert.equal(loops.length, mode === "counted" ? 1 : 0, "wrong wakeup counter mode");
    let saved = plan;
    for (let i = 0; i <= +count; i++) {
      const next = {...plan, last: "10.42.0." + (i % 2 ? 150 : 160)};
      // Vary phase relative to the unmodified controller timer deterministically.
      await sleep(70 + (i * 73) % 211);
      const {trial_id, deadline} = await submit("config", next, next);
      assert.match(trial_id, /^[0-9a-f-]{36}$/);
      assert(deadline > 0);
      if (i < +count) {
        await sleep(70 + (i * 47) % 211);
        const done = await submit("confirm", {trial_id, deadline}, next);
        assert.equal(done.deadline, 0);
        saved = next;
      } else {
        const {state, ...timing} = await active(saved, 42000);
        assert.equal(state.deadline, 0);
        assert(timing.active_us >= deadline * 1e6);
        samples.push({kind: "rollback", deadline_us: deadline * 1e6, ...timing});
      }
    }
    return {profile, loops, frames, samples};
  } finally {
    vm.kill("SIGTERM");
    await exit;
  }
}

mkdirSync(results);
const dir = mkdtempSync(base + "/boot-");
const save = (name, data) =>
    writeFileSync(results + "/" + name + ".json", JSON.stringify(data, null, 2) + "\n", {flag: "wx"});
try {
  const archive = Buffer.concat([root, wired("identity.cpio"), overlay]);
  writeFileSync(dir + "/guest.cpio", archive);
  save("metadata", metadata);
  const runs = [];
  for (const letter of order) {
    const profile = letter === "A" ? "combined" : "split";
    console.log(mode, profile, "boot", runs.length + 1, "of", order.length);
    const run = await boot(profile, dir);
    assert(archive.equals(read(dir + "/guest.cpio")));
    assert.deepEqual(artifact(read(kernel)), metadata.image.kernel);
    assert.deepEqual(artifact(read(disk)), metadata.image.disk);
    summary(metadata, [run]);  // Reject bad clocks before saving a capture.
    save("boot-" + (runs.length + 1), run);
    runs.push(run);
  }
  const table = summary(metadata, runs);
  console.log(table);
  writeFileSync(results + "/summary.md", table + "\n");
} finally {
  rmSync(dir, {recursive: true, force: true});
}
