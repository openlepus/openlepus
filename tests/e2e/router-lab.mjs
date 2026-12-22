import { observeDashboard } from "./observations.mjs";
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { createHash, X509Certificate } from "node:crypto";
import { on, once } from "node:events";
import { appendFileSync, copyFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { appendFile, readFile } from "node:fs/promises";
import { request } from "node:https";
import { openSession, submitSignIn } from "./management-login.mjs";
import { setupCard } from "./setup-card.mjs";
import { connect } from "node:net";
import { createInterface } from "node:readline";
import { chromium } from "playwright-core";
import { loopbackPort } from "./loopback.mjs";
import { buildPath } from "./artifacts.mjs";
import { httpsRoles, httpsTrace } from "./https-trace.mjs";
import { captureHttps } from "./https-packets.mjs";
import { testLog, testLogLevel } from "./trace-steps.mjs";
import { layouts, providers } from "../service-layouts/roles.mjs";

export const efiFirmware = process.env.OPENLEPUS_EFI;
export const directEfi = process.env.OPENLEPUS_DIRECT_EFI;
assert(!directEfi || efiFirmware, "Direct EFI needs its external EFI firmware");
export const direct = directEfi;
export const firmware = efiFirmware;
export const firmwareName = directEfi ? "Direct EFI" : "EFI";
export const rescueBanner = /OpenLepus EFI: Web Rescue/;
export function slotHandoff(slot, trial) {
  return new RegExp("OpenLepus EFI: start slot " + slot + " trial=" + trial);
}
export const servicesProfile = process.env.OPENLEPUS_SERVICES || "combined";
assert(["combined", "split"].includes(servicesProfile) || Object.hasOwn(providers, servicesProfile));
export const nativeDhcp = providers[servicesProfile]?.workers.includes("dhcp") ?? false;
assert(!firmware || servicesProfile === "combined", "Installed firmware uses its built-in profile");
const maintenanceInstallation = process.env.OPENLEPUS_INSTALLED_MAINTENANCE === "1";
const developmentInstallation = process.env.OPENLEPUS_INSTALLED_DEVELOPMENT === "1";
const labReference = process.env.OPENLEPUS_LAB_REFERENCE === "1";
assert(Number(maintenanceInstallation) + Number(developmentInstallation) + Number(labReference) <= 1);
const installation = (direct ? "direct" : "efi") +
  (labReference ? "-lab-reference" : maintenanceInstallation ? "-maintenance" : developmentInstallation ? "-development" : "");
export const images = buildPath(installation);
export const adminIdentity = firmware ? installation + "/admin" : "admin";
export const browserInstall = direct && process.env.OPENLEPUS_BROWSER_INSTALL;
const quick = !firmware && process.env.OPENLEPUS_TEST_MODE === "quick";

export const routerCpus = process.env.OPENLEPUS_ROUTER_CPUS || "1";
assert.match(routerCpus, /^[1-4]$/, "OPENLEPUS_ROUTER_CPUS must be 1 to 4");

const milestones = ["pid1", "http-listener", "routing", "client-start", "discover", "lease", "wired-https", "dashboard", "station-dhcp"];

async function reportStartup(phases, wired) {
  if (!process.env.GITHUB_STEP_SUMMARY) return;
  const emulator = process.env.OPENLEPUS_TEST_EMULATOR === "baseline" ? "baseline" : "pinned";
  const profile = wired ? "Linux (wired device, " + emulator + ", 30 s)" :
    browserInstall ? "Browser installation including transfer" :
    firmware ? firmwareName : "Linux (" + emulator + ", " + (quick ? "quick" : "full") + ")";
  const rows = [
    "### Router startup in ms · " + profile + " · " + routerCpus + " vCPU",
    "",
    "| Phase | " + milestones.join(" | ") + " |",
    "| --- |" + " ---: |".repeat(milestones.length),
  ];
  for (const [name, times] of phases) {
    rows.push("| " + name + " | " + milestones.map(k => times.get(k) ?? "—").join(" | ") + " |");
  }
  await appendFile(process.env.GITHUB_STEP_SUMMARY, rows.join("\n") + "\n\n");
}

// Enable first-connection markers on a disposable copy of the wired guest.
// The standalone device, installed images and relay peers stay unchanged.
function traceProxy(dir, args) {
  writeFileSync(dir + "/https-trace", "");
  const overlay = execFileSync(buildPath("kernel/out/usr/gen_init_cpio"), ["-t", "0", "-"], {
    input:'file /run/https-trace ${TRACE_DIR}/https-trace 0444 0 0\n', env:{...process.env, TRACE_DIR:dir},
  });
  const index = args.indexOf("-initrd") + 1;
  const image = dir + "/trace.cpio";
  copyFileSync(args[index], image);
  appendFileSync(image, overlay);
  args[index] = image;
}

export function boot(t, dir, role, links, port, {rescuePort, failWriteSector, radios, startup, cpus = routerCpus, forwarding, onLine, onSerialData, wired, uplink, probePeer, rescueMode, dnsProbe, dhcpCounts, leaseLifecycle = false, profile = servicesProfile, reuseState = false, scope, linkControl = false} = {}) {
  assert(["combined", "split"].includes(profile) || Object.hasOwn(providers, profile));
  const onboard = role === "router" && firmware;
  assert(!onboard || profile === "combined");
  if (wired) assert(role === "router" && !firmware && (!forwarding || (wired.layout && port === undefined)));
  if (wired?.embedded) {
    assert(!wired.layout && profile === "combined" && process.env.OPENLEPUS_SERVICES === undefined,
      "the embedded device must boot with its own service layout");
  }
  if (wired?.testInitrd) assert(wired.embedded && !wired.layout && !firmware);
  if (wired?.layout?.startsWith("providers")) {
    assert.equal(wired.layout, providers[profile]?.archive);
  } else if (wired?.layout) {
    assert(layouts.includes(wired.layout));
    assert.equal(profile, "combined");
  }
  const args = ["-machine", onboard ? "virt,accel=tcg,acpi=off" : "virt,accel=tcg", "-cpu", "cortex-a57", "-m", onboard ? "512M" : "256M",
    "-nodefaults", "-no-user-config", "-display", "none", "-monitor", "none",
    "-serial", "stdio", "-device", "virtio-rng-device"];
  if (linkControl) {
    assert(role === "router" && !firmware && links.some(([name]) => name === "wan"));
    args.push("-qmp", `unix:${dir}/link-qmp,server=on,wait=off`);
  }
  if (role === "router") args.push("-smp", String(cpus));
  if (onboard) {
    args.push("-bios", firmware);
    if (directEfi) args.push("-kernel", directEfi);
  }
  else if (wired) args.push("-kernel", buildPath("kernel/out/arch/arm64/boot/Image"),
    "-initrd", wired.testInitrd || (wired.layout ? buildPath("layouts", wired.layout, "boot.cpio") :
      buildPath(wired.embedded ? "device" : "wired", "boot.cpio")),
    "-append", "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=" + (wired.layout ? "/observer" : "/init") +
      " OPENLEPUS_ROLE=router mac80211_hwsim.radios=0" +
      " OPENLEPUS_WAN=" + wired.wan + " OPENLEPUS_LAN=" + wired.lan);
  else args.push("-kernel", buildPath("kernel/out/arch/arm64/boot/Image"), "-initrd", role === "router" ? buildPath("admin/router.cpio") : buildPath("lab.cpio"),
    "-append", "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init OPENLEPUS_STATION=verify OPENLEPUS_ROLE=" + role +
      (forwarding && role !== "router" ? " OPENLEPUS_FORWARDING=1" : "") +
      (forwarding && role === "client" && port !== undefined ? " OPENLEPUS_FORWARDING_RELAY=1" : "") +
      (uplink && role !== "router" ? " OPENLEPUS_UPLINK=verify" : "") +
      (uplink && role === "upstream" && ["dns", "native"].includes(profile) ?
        " OPENLEPUS_WAN_ALTERNATE=verify" : "") +
      (quick && role === "router" ? " OPENLEPUS_TRIAL=quick" : "") +
      (radios === undefined ? "" : " mac80211_hwsim.radios=" + radios));
  if (firmware && process.env.OPENLEPUS_LAB_REFERENCE !== "1" && role === "client") {
    args[args.indexOf("-append") + 1] += " OPENLEPUS_ORIGIN=verify";
  }
  // Only the router gets the opt-in profile. Leave the supported kernel
  // command line unchanged for peers and for the default provider.
  if (!onboard && role === "router" && profile !== "combined") {
    args[args.indexOf("-append") + 1] += " OPENLEPUS_SERVICES=" + profile;
    if (profile !== "split" && !wired?.layout) {
      const index = args.indexOf("-initrd") + 1;
      const image = dir + "/services.cpio";
      copyFileSync(args[index], image);
      for (const worker of providers[profile].workers) {
        appendFileSync(image, readFileSync(buildPath(worker + ".cpio")));
      }
      args[index] = image;
    }
  }
  if (scope) {
    assert(role === "router" && !firmware && !wired && profile === "native" && !reuseState);
    assert(["shared", "separate"].includes(scope));
    if (scope === "shared") args[args.indexOf("-append") + 1] += " OPENLEPUS_LAN_BRIDGE=1";
  }
  const rescueClient = role === "rescue-client";
  if (rescueClient) {
    assert(!forwarding && !rescuePort && !wired && !uplink && port === undefined && radios === 0);
    assert.deepEqual(links, [["lan", "03:02"]]);
    assert(["dhcp", "static", "dns", "dns-auto"].includes(rescueMode));
    assert(dnsProbe === true || typeof onLine === "function");
    args[args.indexOf("-append") + 1] += " OPENLEPUS_RESCUE_CLIENT=" + rescueMode;
  }
  if (dnsProbe) {
    assert(!firmware && !wired && !forwarding);
    assert(["router","lease"].includes(role) || (role === "client" && uplink) || (rescueClient && rescueMode === "dns"));
    args[args.indexOf("-append") + 1] += " OPENLEPUS_DNS_PROBE=verify";
  }
  if (dhcpCounts) {
    assert(role === "router" && !firmware && !wired && radios === 0 && port === undefined);
    assert(providers[profile]?.workers.includes("dhcp"));
    args[args.indexOf("-append") + 1] += " OPENLEPUS_DHCP_COUNTS=verify";
  }
  if (leaseLifecycle) {
    assert(role === "lease" && !firmware && !wired && !forwarding && radios === 0 && port === undefined);
    assert.deepEqual(links, [["peer","03:02"]]);
    args[args.indexOf("-append") + 1] += " OPENLEPUS_LEASE_LIFECYCLE=verify";
  }
  if (role === "probe-server" || role === "probe-client") {
    assert(!forwarding && !rescuePort && port === undefined && links.length === 1);
    if (role === "probe-client") {
      assert(["linux", "rescue", "control"].includes(probePeer));
      args[args.indexOf("-append") + 1] += " OPENLEPUS_PROBE_PEER=" + probePeer;
    }
  }
  for (const [name, mac] of links) {
    // This isolated LAN forwards directly to the device. The DHCP check
    // uses a separate socket-only LAN with no QEMU user network.
    if (wired && name === "lan" && port !== undefined) {
      args.push("-netdev", "user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:"+port+"-10.42.0.1:443",
        "-device", "virtio-net-device,netdev=lan,mac=52:54:00:00:"+mac);
      continue;
    }
    // For time to first forwarding, both peers listen before the router boots.
    const listen = forwarding ? role !== "router" : role === "router" || role === "probe-server";
    const server = listen ? "on" : "off";
    args.push("-netdev", `stream,id=${name},server=${server},addr.type=unix,addr.path=${dir}/${name}`,
      "-device", `virtio-net-device,netdev=${name},mac=52:54:00:00:${mac}${linkControl ? `,id=port-${name}` : ""}`);
  }
  if (rescuePort) args.push("-netdev", "user,id=rescue,restrict=on,hostfwd=tcp:127.0.0.1:"+rescuePort+"-10.0.2.15:80",
    "-device","virtio-net-device,netdev=rescue,mac=52:54:00:00:03:01");
  if (role === "router" && wired?.stateDisk !== "missing") {
    const disk = dir + "/state.img";
    if (onboard && !existsSync(disk)) execFileSync("cp", ["--sparse=always", images+"/factory.img", disk]);
    const readOnly = wired?.stateDisk === "read-only";
    if (!onboard && (reuseState || wired?.reuseState)) {
      assert(existsSync(disk), "missing state disk for a cold boot");
    } else if (!onboard) {
      const seed = readOnly || wired?.seed || scope ? ["-d", dir + "/seed"] : [];
      execFileSync("mkfs.ext4", ["-q", "-F", ...seed, disk, "24M"]);
    }
    const mode = readOnly ? ",readonly=on" : "";
    let file = "file=" + disk;
    if (failWriteSector !== undefined) {
      // Inject EIO once at the selected sector. Keep reads and retries on the real disk path.
      assert(browserInstall && rescuePort && Number.isSafeInteger(failWriteSector) && failWriteSector >= 0);
      file = "file.driver=blkdebug,file.image.driver=file,file.image.filename=" + disk +
        ",file.inject-error.0.event=write_aio,file.inject-error.0.iotype=write" +
        ",file.inject-error.0.errno=5,file.inject-error.0.once=on,file.inject-error.0.sector=" + failWriteSector;
    }
    args.push("-drive", file + ",format=raw,if=none,id=state" + mode, "-device", "virtio-blk-device,drive=state");
  }
  if (port !== undefined && !wired) args.push("-netdev", `user,id=host,restrict=on,hostfwd=tcp:127.0.0.1:${port}-10.0.2.15:443`,
    "-device", "virtio-net-device,netdev=host,mac=52:54:00:00:03:01");
  const directPage = wired && !wired.layout && port !== undefined;
  let roles = directPage ? httpsRoles({embedded: wired.embedded}) : undefined;
  const diagnostics = directPage && testLogLevel() !== "off";
  const proxyExpected = diagnostics && !wired.embedded;
  if (proxyExpected) traceProxy(dir, args);
  const packets = diagnostics ?
    captureHttps(args, dir, port, process.env.OPENLEPUS_HTTPS_CAPTURE) : undefined;
  let phase = "cold";
  let managerStarts = 0;
  let marks = new Map();
  const phases = new Map([[phase, marks]]);
  if (startup) t.after(() => reportStartup(phases, wired));
  function mark(name) {
    if (forwarding || role !== "router" || marks.has(name)) return;
    const ms = Math.round(performance.now() - started);
    marks.set(name, ms);
    if (name === "wired-https") roles?.verify(t);
    t.diagnostic(`router ${phase} ${name} ${ms} ms`);
    if (startup && name === "dashboard") {
      // A second attempt can hide a failed manager startup behind a healthy
      // first page. Count launches before any deliberate service restart.
      t.diagnostic(`router ${phase} manager starts ${managerStarts}`);
      assert.equal(managerStarts, 1, phase + " boot should reach the dashboard on the first manager start");
    }
  }
  let started = performance.now();
  const trace = proxyExpected || packets ? httpsTrace({proxyExpected}) : undefined;
  if (role === "router") forwarding?.begin("cold", started);
  const vm = spawn("qemu-system-aarch64", args, { stdio: ["pipe", "pipe", "inherit"] });
  if (onSerialData) vm.stdout.on("data", onSerialData);
  const closed = once(vm, "close");
  const stopping = new AbortController();
  async function stop() {
    // A switch attached after boot must close its streams before SIGKILL.
    stopping.abort();
    vm.kill("SIGKILL");
    await packets?.(false);
    await closed;
  }
  t.after(stop);
  const serial = createInterface({input: vm.stdout});
  // The Rescue client consumes its own multiplexed stream immediately.
  // Do not queue a second copy of browser payloads for expect() or logs.
  const lines = rescueClient && !dnsProbe ? undefined : serial[Symbol.asyncIterator]();
  const tail = [];
  let clientLease, changingRelay = false;
  serial.on("line", line => {
    trace?.serial(line);
    roles?.observe(line);
    // Timestamp receipt, independent of how far the test has read the serial queue.
    forwarding?.observe(role, line, performance.now());
    onLine?.(line);
    if (rescueClient && line.startsWith("wr data ")) return;
    if (role === "client") {
      // The old relay can still forward a snapshot while udhcpc negotiates.
      // An unchanged lease keeps the listener. A new one replaces it.
      if (line.startsWith("udhcpc: broadcasting discover")) changingRelay = true;
      if (line.startsWith("lease=")) {
        changingRelay = line !== clientLease;
        clientLease = line;
      }
      if (line === "relay ready") changingRelay = false;
    }
    if (line === "init: ready pid=1") mark("pid1");
    if (startup && /^init: started pid=\d+$/.test(line)) managerStarts++;
    if (line === "OpenLepus OS  manager ready" || line.startsWith("OpenLepus OS  http://")) mark("http-listener");
    if (line.startsWith("routing ready ")) mark("routing");
    if (line === "station DHCP ready") mark("station-dhcp");
    if (process.env.LAB_TRACE) console.log(role, line);
    if (tail.length > 30) tail.shift();
    tail.push(line);
  });
  async function read(pattern) {
    assert(lines, "Rescue client uses onLine");
    // Independently scheduled boot tasks may report in either order.
    const pending = Array.isArray(pattern) ? [...pattern] : [pattern];
    for (;;) {
      const { value, done } = await lines.next();
      assert(!done, role + " exited: " + tail.join("\n"));
      for (const [index, expected] of pending.entries()) {
        const match = value.match(expected);
        if (!match) continue;
        if (pending.length === 1) return match;
        pending.splice(index, 1);
        break;
      }
    }
  }
  function beginReboot() {
    phase = "warm";
    managerStarts = 0;
    if (directPage) roles = httpsRoles({embedded: wired.embedded});
    marks = new Map();
    phases.set(phase, marks);
    started = performance.now();
    forwarding?.begin(phase, started);
  }
  return {
    mark,
    trace,
    packets,
    beginReboot,
    stop,
    stopping: stopping.signal,
    get phase() { return stopping.signal.aborted ? "teardown" : phase; },
    scope,
    async setLink(name, up) {
      assert(linkControl && name === "wan" && typeof up === "boolean");
      const socket = connect(dir + "/link-qmp");
      socket.setTimeout(5000, () => socket.destroy(new Error("QMP timeout")));
      try {
        const lines = createInterface({input:socket})[Symbol.asyncIterator]();
        assert(JSON.parse((await lines.next()).value).QMP);
        async function query(execute, args) {
          socket.write(JSON.stringify({execute, arguments:args}) + "\n");
          for (;;) {
            const response = JSON.parse((await lines.next()).value);
            if (response.event) continue;
            assert(!response.error, response.error?.desc);
            return response.return;
          }
        }
        await query("qmp_capabilities");
        await query("set_link", {name:`port-${name}`, up});
      } finally { socket.destroy(); }
    },
    async waitForRelay() {
      assert.equal(role, "client");
      if (!changingRelay) return;
      for await (const _ of on(serial, "line", {signal:AbortSignal.timeout(50000)})) {
        if (!changingRelay) return;
      }
    },
    // Unlike expect(), this only accepts evidence emitted after the caller's
    // recovery checkpoint. A client can have minutes of queued probe lines.
    async live(pattern, timeout = 30000) {
      for await (const [line] of on(serial, "line", {signal:AbortSignal.timeout(timeout)})) {
        if (pattern.test(line)) return;
      }
    },
    send(command) {
      if (command === "reboot") beginReboot();
      vm.stdin.write(command + "\n");
    },
    async expect(pattern, timeout = 50000) {
      let timer;
      try {
        return await Promise.race([read(pattern), new Promise((_, reject) => {
          timer = setTimeout(() => reject(new Error(role + " missing " + pattern + "\n" + tail.join("\n"))), timeout);
        })]);
      } finally {
        clearTimeout(timer);
      }
    },
  };
}

// Check the public wire contract independently of the MoonBit decoder.
export const radioServices = ["AccessPoint", "WirelessDhcpDns"];
export const wiredServices = ["Forwarding", "LanDhcpDns", "ManagementProxy"];
const allServices = [...radioServices, ...wiredServices].sort();

export async function connectLab(t, dir, router, observePage) {
  await router.expect(/routing ready/);
  const installedNative = firmware && process.env.OPENLEPUS_LAB_REFERENCE !== "1";
  const windows = await router.expect(installedNative ? /^trial windows wired=(\d+)$/ : /^trial windows wired=(\d+) wireless=(\d+)$/);
  assert.deepEqual(windows.slice(1).map(Number), installedNative ? [30] : quick ? [15, 6] : [30, 30]);
  t.diagnostic(windows[0]);
  // IPv4 management does not depend on the station's deliberate bad-password
  // trial. Start both peers now and consume the queued radio events afterward.
  const upstream = boot(t, dir, "upstream", [["wan","01:02"]]);
  const port = await loopbackPort();
  let acquiring = true;
  router.mark("client-start");
  const client = boot(t, dir, "client", [["lan","02:02"]], port, {
    onLine(line) {
      if (!acquiring) return;
      if (line.includes("udhcpc: broadcasting discover")) router.mark("discover");
      if (line.startsWith("lease=")) {
        router.mark("lease");
        acquiring = false;
      }
    },
  });
  const lease = await client.expect(/lease=10\.42\.0\.1(?:[0-4]\d|50) mask=255\.255\.255\.0 gateway=10\.42\.0\.1 dns=10\.42\.0\.1$/);
  t.diagnostic(lease[0]);
  await client.expect(/^relay ready$/);
  const services = installedNative ? wiredServices : router.scope === "shared" ? allServices.filter(s => s !== "WirelessDhcpDns") : allServices;
  const page = await admin(t, port, {router, observePage, services});
  await upstream.expect(/upstream ready, WAN management denied/);
  if (installedNative && direct) {
    await router.expect(/persistent data mounted/);
  } else if (installedNative) {
    // Installed native virt has no simulated radio.
  } else if (direct) {
    await router.expect([/persistent data mounted/, /simulated radios ready/, /station associated/, /station DHCP ready/]);
  } else {
    await router.expect(/simulated radios ready/);
    if (!firmware) await router.expect(/station mismatch rejected/);
    await router.expect(/station associated/);
    await router.expect(/station DHCP ready/);
  }
  if (!firmware) await router.expect(/station management denied/);
  if (!firmware) await router.expect(/station source=192\.0\.2\.2/);
  const translated = /^probe source=192\.0\.2\.2$/;
  await client.expect(translated);
  await page.locator('#wan-link[data-state="up"]').waitFor();
  assert.equal(await page.locator("#wan-ip").textContent(), "192.0.2.2/24");
  assert.equal(await page.locator("#lan-ip").textContent(), "10.42.0.1/24");
  await page.locator("#leases").filter({hasText:/openlepus-client.*10\.42\.0\./}).waitFor();
  return {upstream, client, page, translated};
}

async function initialHealth(page, services) {
  const feed = await page.waitForEvent("observation", { timeout: 15000 });
  const { payload } = await feed.waitForFrame({
    timeout: 15000,
    predicate({payload}) {
      const health = JSON.parse(payload).data?.["network.status"]?.health;
      return health?.length === services.length && health.every(s => s.condition === "Ready");
    },
  });
  const { health, controller } = JSON.parse(payload).data["network.status"];
  assert.equal(controller, "Current");
  assert.deepEqual(health.map(s => s.service).sort(), services);
  for (const status of health) assert.match(status.repairs, /^\d+$/);
}

export async function admin(t, port, {
  firstOnly = false,
  services = allServices, router, identity = adminIdentity, observePage, card, locale = "zh-CN", viewport, trace = router?.trace,
} = {}) {
  const ca = await readFile(buildPath(identity, "server.crt"));
  const certificate = new X509Certificate(ca);
  if (card) {
    assert(certificate.subject === "CN=" + card.device && certificate.fingerprint256 === card.fingerprint,
      "the setup card must match the TLS identity before sign-in");
  }
  const {password, username} = card ?? setupCard(identity);
  const origin = "https://127.0.0.1:" + port;
  function check(path, method, cookie, first) {
    return new Promise((resolve, reject) => {
      const started = performance.now();
      let stage = "connecting";
      const req = request(origin + path, { method, ca, headers:cookie ? {cookie} : {}, agent: false, timeout: 8000 }, response => {
        response.on("error", reject);
        response.once("end", () => {
          if (!response.complete) reject(new Error("incomplete response"));
          else if (response.headers["www-authenticate"]) reject(new Error("unexpected authentication challenge"));
          else resolve(response.statusCode);
        });
        response.resume();
      });
      first?.request(req);
      req.on("socket", socket => {
        socket.once("connect", () => { stage = "connected"; });
        socket.once("secureConnect", () => { stage = "TLS ready"; });
      });
      req.on("error", error => {
        const ms = Math.round(performance.now() - started);
        if (!first && level !== "off") t.diagnostic(identity + " " + method + " " + path + " " + stage + " after " + ms + " ms");
        reject(error);
      });
      req.on("timeout", () => req.destroy(new Error("admin timeout")));
      req.end();
    });
  }
  const level = testLogLevel();
  // Register before sending so cancellation still has a partial timeline.
  let outcome = "cancelled", reason = "cancelled";
  if (trace) t.after(() => testLog(t, level, outcome,
    "Wired HTTPS first GET and authenticated follow-up complete, proxy=" + (!trace.proxyExpected ? "off" : trace.proxy ? "seen" : "missing"),
    () => trace.report(reason)));
  try {
    assert.equal(await check("/login", "GET", undefined, trace), 200);
    if (firstOnly) {
      const cookie = await openSession(origin, ca, username, password);
      assert.equal(await check("/", "GET", cookie), 200);
    }
    router?.mark("wired-https");
    outcome = reason = "ok";
    if (firstOnly) await trace?.drain();
  } catch (error) {
    outcome = "failed";
    reason = error;
    await trace?.drain();
    throw error;
  } finally {
    const detail = await router?.packets?.(outcome === "failed" || level === "debug");
    if (detail) t.diagnostic(detail);
  }
  if (firstOnly) return;
  const key = certificate.publicKey.export({type:"spki",format:"der"});
  const pin = createHash("sha256").update(key).digest("base64");
  const browser = await chromium.launch({channel:"chrome",args:["--ignore-certificate-errors-spki-list="+pin]});
  t.after(() => browser.close());
  const page = await browser.newPage({
    locale, viewport,
  });
  manageLogin(page, {origin, username, password});
  await observeDashboard(page);
  observePage?.(page);
  page.on("observation", feed => feed.on("frame", ({payload}) => {
    assert(!String(payload).includes('"password"'), "private field in subscription");
    if (card) assert(!String(payload).includes(password), "private login in subscription");
  }));
  async function openDashboard() {
    await reauthenticate(page);
    router?.mark("dashboard");
  }
  await Promise.all([!firmware && initialHealth(page, services), openDashboard()]);
  // Check denied requests once per boot path, outside the startup measurement.
  if (router) {
    assert.equal(await check("/api/v1/update", "POST"), 401);
    assert.equal(await check("/api/v1/system", "GET"), 401);
    if (card) assert.equal(await check("/api/v1/listeners", "GET"), 401);
    if (card) assert.equal(await check("/api/v1/processes", "GET"), 401);
    if (card) assert.equal(await check("/api/v1/diagnostics/probe", "POST"), 401);
    if (card) assert.equal(await check("/api/v1/filesystems", "GET"), 401);
    assert.equal(await check("/api/v1/wireless", "POST"), 401);
    assert.equal(await check("/api/v1/config", "POST"), 401);
    assert.equal(await check("/", "GET"), 303);
  }
  return page;
}

const browserLogins = new WeakMap();

// A wired trial, rollback or reboot replaces the HTTPS worker. Simulate
// the operator signing back in without navigating away from the live view.
function manageLogin(page, login) {
  browserLogins.set(page, login);
  page.on("response", response => {
    if (response.status() !== 401 || response.url() !== login.origin + "/api/v1/events" || login.pending) return;
    login.pending = signInAgain(page, login).catch(error => {
      if (!page.isClosed()) throw error;
    }).finally(() => { login.pending = undefined; });
  });
}

async function signInAgain(page, login) {
  const again = page.locator("#sign-in-again:visible");
  await again.waitFor();
  assert.equal(new URL(page.url()).origin, login.origin);
  const [tab] = await Promise.all([page.context().waitForEvent("page"), again.click()]);
  try {
    await tab.waitForURL(login.origin + "/login");
    await submitSignIn(tab, login.username, login.password);
  } finally { await tab.close(); }
  await again.waitFor({state:"hidden"});
}

export async function resumeManagement(page, ready = page.locator('#status[data-state="fresh"]')) {
  const login = browserLogins.get(page);
  assert(login, "page does not belong to a provisioned Linux guest");
  const form = page.locator('form[method="post"][action="/login"]');
  await ready.or(form).first().waitFor({timeout:60000});
  if (await form.isVisible()) {
    await submitSignIn(page, login.username, login.password);
  }
  await ready.waitFor({timeout:60000});
}

export async function reauthenticate(page) {
  const login = browserLogins.get(page);
  assert(login, "page does not belong to a provisioned Linux guest");
  await page.goto(login.origin);
  await resumeManagement(page);
}

export async function secondAdmin(page, identity = adminIdentity) {
  const origin = new URL(page.url()).origin;
  const {username, password} = setupCard(identity);
  const other = await page.context().browser().newPage({
    locale: "en-GB",
    viewport: { width:390, height:844 },
  });
  manageLogin(other, {origin, username, password});
  await observeDashboard(other);
  await reauthenticate(other);
  return other;
}

export async function subscriptionOnReload(page, {navigate = () => page.reload(), history = false} = {}) {
  // The old document can reconnect between the reload request and the
  // navigation commit. Its feed might close before receiving a snapshot.
  let committed = false;
  const navigated = frame => {
    if (frame === page.mainFrame()) committed = true;
  };
  page.on("framenavigated", navigated);
  const next = page.waitForEvent("observation", {
    predicate: feed => committed && (!history || feed.history),
  }).then(async feed => {
    const {payload} = await feed.waitForFrame({
      predicate: ({payload}) => JSON.parse(payload).type === "snapshot",
    });
    return {feed, data:JSON.parse(payload).data};
  });
  try {
    async function reopen() {
      await navigate();
      if (new URL(page.url()).pathname === "/login") await resumeManagement(page);
    }
    const [subscription] = await Promise.all([next, reopen()]);
    await page.locator("#status[data-state=fresh]").waitFor();
    return subscription;
  } catch (error) {
    throw new Error("dashboard reload " + (committed ? "after" : "before") + " commit", {cause:error});
  } finally {
    page.off("framenavigated", navigated);
  }
}

export async function networkOnReload(page) {
  return (await subscriptionOnReload(page)).data["network.status"];
}

export async function localizedError(page, path, body, status, code, lang, message) {
  const reply = await page.evaluate(async ({path,body,lang}) => {
    const r = await fetch("/api/v1/" + path, {
      method:"POST", headers:{"Content-Type":"application/json","Accept-Language":lang},
      body:JSON.stringify(body),
    });
    return [r.status, r.headers.get("X-OpenLepus-Code"), r.headers.get("Content-Language"),
      JSON.parse(r.headers.get("X-OpenLepus-Params")), await r.text()];
  }, {path,body,lang});
  assert.deepEqual(reply, [status, code, lang, {}, message]);
}
