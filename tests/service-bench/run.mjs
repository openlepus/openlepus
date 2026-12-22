// Drive the real HTTPS manager. Optionally keep one wired dashboard subscribed.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { artifact, manifest, sha } from "../e2e/public-archive.mjs";
import { once } from "node:events";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { request } from "node:https";
import { createInterface } from "node:readline";
import { setTimeout as sleep } from "node:timers/promises";
import { buildPath } from "../e2e/artifacts.mjs";
import { loopbackPort } from "../e2e/loopback.mjs";
import { openSession } from "../e2e/management-login.mjs";
import { setupCard } from "../e2e/setup-card.mjs";
import { overlays, profiles, roles, verify, workerName } from "./profiles.mjs";
import { summary } from "./summary.mjs";

process.umask(0o077);
const [mode, label, order = "ABBAAB", windowSec = "60", count = "20", cpu = "1",
       workload = "idle"] = process.argv.slice(2);
assert(["plain", "counted"].includes(mode) && label && /^[a-zA-Z0-9_-]+$/.test(label));
assert(/^[ABCDE]{1,20}$/.test(order) && ["1", "2"].includes(cpu), "use A–E and one or two vCPUs");
assert(Number.isInteger(+count) && +count >= 0 && +count <= 100);
assert(workload === "idle" || (workload === "managed" && +count === 0),
       "use zero trials with a managed idle window");
const dashboard = workload === "managed" ? await import("../e2e/router-lab.mjs") : null;
assert(Number.isInteger(+windowSec) && +windowSec >= 1 && +windowSec <= 300);
const base = "tests/service-bench/_build";
const out = base + "/" + mode;
const results = out + "/" + label;
const read = readFileSync;
const disk = base + "/blank.ext4", kernel = buildPath("kernel/out/arch/arm64/boot/Image");
const wired = name => read(buildPath("wired", name));
const ca = wired("server.crt");
const {username, password} = setupCard("wired");
const root = read(out + "/root.cpio"), overlay = read(out + "/observer.cpio");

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
const workers = {}, archives = {};
for (const role of new Set([...order].flatMap(letter => overlays(profiles[letter])))) {
  const name = workerName(role);
  const path = "usr/sbin/" + name;
  const bytes = read(out + "/" + role + ".cpio");
  const elf = read(buildPath("aarch64/" + name));
  const entry = {path, mode: "100755", uid: 0, gid: 0, ...artifact(elf)};
  assert.deepEqual(manifest(bytes), [entry], "unexpected standalone worker overlay");
  assert(!files.some(e => e.path === path));
  workers[role] = {elf: entry, cpio: artifact(bytes)};
  archives[role] = bytes;
}
// Compare public wired images without counting the observer, counter or identity.
// The common root retains dnsmasq even if neither role uses it.
const packages = {};
for (const letter of new Set(order)) {
  const profile = profiles[letter];
  const extras = overlays(profile);
  const combined = Buffer.concat([original, ...extras.map(role => archives[role])]);
  const entries = [...originalFiles, ...extras.map(role => workers[role].elf)];
  const binaries = roles(profile).map(({role, exe}) => {
    const elf = entries.find(e => e.path === exe.slice(1));
    assert(elf, profile + " missing " + exe);
    return {role, elf};
  });
  const unique = new Map(binaries.map(({elf}) => [elf.path, elf.bytes]));
  packages[profile] = {
    binaries, providerBytes: [...unique.values()].reduce((a, b) => a + b, 0),
    root: artifact(combined),
    gzip: artifact(execFileSync("gzip", ["-n", "-1", "-c"], {input: combined, maxBuffer: combined.length}))
  };
}
const metadata = {
  mode,
  workload,
  order,
  windowSec: +windowSec,
  confirmations: +count,
  cpu: "cortex-a57",
  cpus: +cpu,
  ramMiB: 256,
  machine: "virt,accel=tcg",
  provider,
  workers,
  packages,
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
  const origin = "https://127.0.0.1:" + port;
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
  // Reuse the pinned certificate and normal dashboard. Require one live
  // network subscription from before the first census until after the last.
  let opening, close, dashboardError, observations = 0, updates = 0, disconnected = false;
  let ready = false, listening = false;
  async function readUntil(kind, timeout) {
    const timer = setTimeout(() => vm.kill("SIGTERM"), timeout);
    try {
      for (;;) {
        const {value: line, done} = await serial.next();
        assert(!done, "guest closed waiting for " + kind);
        if (line.startsWith("routing ready ")) ready = true;
        if (line.startsWith("OpenLepus OS  manager ready")) listening = true;
        if (dashboard && ready && listening && !opening) {
          opening = dashboard.admin({after: fn => close = fn, diagnostic: console.log}, port, {
            services: dashboard.wiredServices, identity: "wired",
            observePage: p => p.on("observation", feed => {
              observations++;
              feed.on("close", () => disconnected = true);
              feed.on("frame", ({payload}) => {
                if (JSON.parse(payload).data?.["network.status"]) updates++;
              });
            }),
          }).catch(error => {
            dashboardError = error;
            vm.kill("SIGTERM");
          });
        }
        if (!line.startsWith("X3 ")) continue;
        const [, type, ...args] = line.split(" ");
        if (type === "error") throw Error("observer " + args.join(" "));
        if (type === "loop") {
          loops.push(args.map(Number));
          continue;
        }
        if (["mem", "proc", "file", "sys", "workers"].includes(type)) {
          const i = Number(args.shift());
          const frame = frames[i] ??= {processes: [], files: {}};
          if (type === "mem") {
            if (dashboard && i === 0) {
              assert(updates > 0, "dashboard subscribed too late for this window");
              updates = 0;
            }
            const [at_us, total_kib, available_kib, cached_kib] = args.map(Number);
            frame.mem = {at_us, total_kib, available_kib, cached_kib, used_kib: total_kib - available_kib};
          } else if (type === "sys") {
            const [at_us, busy, idle, io, created, hz] = args.map(Number);
            frame.sys = {at_us, busy, idle, io, created, hz};
          } else if (type === "workers") {
            assert(!frame.pidfiles, "duplicate PID record");
            frame.pidfiles = {dhcp: Number(args[0]), dns: Number(args[1]), https: Number(args[2])};
          } else if (type === "proc") {
            const exe = args[2];
            const [pid, born, , rss_kib, hwm_kib, pss_kib, ticks, main_vcs, threads, flags, last,
                   argv_bytes, parent] = args.map(Number);
            frame.processes.push({
              pid, born, exe, rss_kib, hwm_kib, pss_kib, ticks, main_vcs, threads, flags, last, argv_bytes, parent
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
  let cookie;
  async function post(path, body) {
    const data = JSON.stringify(body), t = performance.now();
    await new Promise((ok, bad) => {
      const req = request({
        ca,
        hostname: "127.0.0.1",
        port,
        agent: false,
        method: "POST",
        path: "/api/v1/" + path,
        signal: AbortSignal.timeout(8000),
        headers: {
          cookie,
          Origin: origin,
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
  async function active(expected, wait) {
    const [seq, at, read, dns, ...record] = await readUntil("active", wait);
    assert.equal(+seq, samples.length + 2, "missing or duplicate active sample");
    verify(frames[+seq], profile, expected.last);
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
    verify(frames[0], profile, plan.last);
    verify(frames[1], profile, plan.last);
    assert.equal(loops.length, mode === "counted" ? 1 : 0, "wrong wakeup counter mode");
    if (dashboard) {
      const page = await opening;
      assert(page && observations === 1 && !disconnected && updates > 1, "expected a live wired subscription");
      assert.equal(await page.locator("#status").getAttribute("data-state"), "fresh");
    }
    if (+count === 0) return {profile, loops, frames, samples, updates};
    cookie = await openSession(origin, ca, username, password);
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
    await opening;
    await close?.();
    if (dashboardError) throw dashboardError;
  }
}

mkdirSync(results);
const dir = mkdtempSync(base + "/boot-");
const save = (name, data) =>
    writeFileSync(results + "/" + name + ".json", JSON.stringify(data, null, 2) + "\n", {flag: "wx"});
try {
  const provisioned = wired("identity.cpio");
  save("metadata", metadata);
  const runs = [];
  for (const letter of order) {
    const profile = profiles[letter];
    const archive = Buffer.concat([root, ...overlays(profile).map(role => archives[role]), provisioned, overlay]);
    writeFileSync(dir + "/guest.cpio", archive);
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
