import { observeDashboard } from "./observations.mjs";
import { packRoot, rootDisk } from "./root.mjs";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash, X509Certificate } from "node:crypto";
import { ownGuest } from "./guest-process.mjs";
import { on } from "node:events";
import { existsSync, readFileSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { request } from "node:https";
import { connect } from "node:net";
import { createInterface } from "node:readline";
import { createRequire } from "node:module";
import { buildPath } from "./artifacts.mjs";
import { layouts, providers } from "../roles.mjs";

export const efiFirmware = process.env.OPENLEPUS_EFI;
export const directEfi = process.env.OPENLEPUS_DIRECT_EFI;
assert(!directEfi || efiFirmware, "Direct EFI needs its external EFI firmware");
export const direct = directEfi;
export const firmware = efiFirmware;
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
const quick = !firmware && process.env.OPENLEPUS_TEST_MODE === "quick";

export const routerCpus = process.env.OPENLEPUS_ROUTER_CPUS || "1";
assert.match(routerCpus, /^[1-4]$/, "OPENLEPUS_ROUTER_CPUS must be 1 to 4");

export function boot(t, dir, role, links, port, {radios, cpus = routerCpus, onLine, wired, uplink, dnsProbe, dhcpCounts, profile = servicesProfile, reuseState = false, linkControl = false} = {}) {
  assert(["combined", "split"].includes(profile) || Object.hasOwn(providers, profile));
  const onboard = role === "router" && firmware;
  assert(!onboard || profile === "combined");
  if (wired) assert(role === "router" && !firmware);
  if (wired?.embedded) {
    assert(!wired.layout && profile === "combined" && process.env.OPENLEPUS_SERVICES === undefined,
      "the embedded device must boot with its own service layout");
  }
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
  let system;
  if (!onboard) {
    const folder = wired ? (wired.embedded ? "device" : "wired") : "admin";
    if (role !== "router") system = buildPath("lab.sqfs");
    else if (wired?.layout) system = buildPath("layouts", wired.layout, "root.sqfs");
    else if (profile === "combined" || profile === "split") system = buildPath(folder, "root.sqfs");
    else {
      const layers = folder === "device" ? [buildPath("device/boot.cpio")] : [buildPath(folder, "router.cpio")];
      if (folder === "wired") layers.push(buildPath("wired/identity.cpio"));
      system = packRoot(dir + "/services.sqfs", ...layers, ...providers[profile].workers.map(w => buildPath(w + ".cpio")));
    }
  }
  if (onboard) {
    args.push("-bios", firmware);
    if (directEfi) args.push("-kernel", directEfi);
  }
  else if (wired) args.push("-kernel", buildPath("kernel/out/arch/arm64/boot/Image"),
    ...rootDisk(system),
    "-append", "console=ttyAMA0 earlycon=pl011,0x09000000 root=/dev/sda rootfstype=squashfs rootwait ro init=" + (wired.layout ? "/observer" : "/init") +
      " OPENLEPUS_ROLE=router mac80211_hwsim.radios=0" +
      " OPENLEPUS_WAN=" + wired.wan + " OPENLEPUS_LAN=" + wired.lan);
  else args.push("-kernel", buildPath("kernel/out/arch/arm64/boot/Image"), ...rootDisk(system),
    "-append", "console=ttyAMA0 earlycon=pl011,0x09000000 root=/dev/sda rootfstype=squashfs rootwait ro init=/init OPENLEPUS_STATION=verify OPENLEPUS_ROLE=" + role +
      (uplink && role !== "router" ? " OPENLEPUS_UPLINK=verify" : "") +
      (uplink && role === "upstream" && ["dns", "native"].includes(profile) ?
        " OPENLEPUS_WAN_ALTERNATE=verify" : "") +
      (quick && role === "router" ? " OPENLEPUS_TRIAL=quick" : "") +
      (radios === undefined ? "" : " mac80211_hwsim.radios=" + radios));
  // Only the router gets the opt-in profile. Leave the supported kernel
  // command line unchanged for peers and for the default provider.
  if (!onboard && role === "router" && profile !== "combined") {
    args[args.indexOf("-append") + 1] += " OPENLEPUS_SERVICES=" + profile;
  }
  if (dnsProbe) {
    assert(!firmware && !wired);
    assert(["router","lease"].includes(role) || (role === "client" && uplink));
    args[args.indexOf("-append") + 1] += " OPENLEPUS_DNS_PROBE=verify";
  }
  if (dhcpCounts) {
    assert(role === "router" && !firmware && !wired && radios === 0 && port === undefined);
    assert(providers[profile]?.workers.includes("dhcp"));
    args[args.indexOf("-append") + 1] += " OPENLEPUS_DHCP_COUNTS=verify";
  }
  for (const [name, mac] of links) {
    // This isolated LAN forwards directly to the device. The DHCP check
    // uses a separate socket-only LAN with no QEMU user network.
    if (wired && name === "lan" && port !== undefined) {
      args.push("-netdev", "user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:"+port+"-10.42.0.1:443",
        "-device", "virtio-net-device,netdev=lan,mac=52:54:00:00:"+mac);
      continue;
    }
    const listen = role === "router";
    const server = listen ? "on" : "off";
    args.push("-netdev", `stream,id=${name},server=${server},addr.type=unix,addr.path=${dir}/${name}`,
      "-device", `virtio-net-device,netdev=${name},mac=52:54:00:00:${mac}${linkControl ? `,id=port-${name}` : ""}`);
  }
  if (role === "router" && wired?.stateDisk !== "missing") {
    const disk = dir + "/state.img";
    if (onboard && !existsSync(disk)) execFileSync("cp", ["--sparse=always", images+"/factory.img", disk]);
    const readOnly = wired?.stateDisk === "read-only";
    if (!onboard && (reuseState || wired?.reuseState)) {
      assert(existsSync(disk), "missing state disk for a cold boot");
    } else if (!onboard) {
      const seed = readOnly || wired?.seed ? ["-d", dir + "/seed"] : [];
      execFileSync("mkfs.ext4", ["-q", "-F", ...seed, disk, "24M"]);
    }
    const mode = readOnly ? ",readonly=on" : "";
    let file = "file=" + disk;
    args.push("-drive", file + ",format=raw,if=none,id=state" + mode, "-device", "virtio-blk-device,drive=state");
  }
  if (port !== undefined && !wired) args.push("-netdev", `user,id=host,restrict=on,hostfwd=tcp:127.0.0.1:${port}-10.0.2.15:443`,
    "-device", "virtio-net-device,netdev=host,mac=52:54:00:00:03:01");
  const stopping = new AbortController();
  // Close attached switch streams before signalling the machine.
  const guest = ownGuest(t, args, {stdin:"pipe", beforeStop:() => stopping.abort()});
  const {vm} = guest;
  async function stop() {
    await guest.stop();
    await guest.finish();
  }
  t.after(stop);
  const serial = createInterface({input: vm.stdout});
  const lines = serial[Symbol.asyncIterator]();
  const tail = [];
  serial.on("line", line => {
    onLine?.(line);
    if (process.env.LAB_TRACE) console.log(role, line);
    if (tail.length > 30) tail.shift();
    tail.push(line);
  });
  async function read(pattern) {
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
  return {
    stop,
    stopping: stopping.signal,
    get phase() { return stopping.signal.aborted ? "teardown" : "running"; },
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
    // Unlike expect(), this only accepts evidence emitted after the caller's
    // recovery checkpoint. A client can have minutes of queued probe lines.
    async live(pattern, timeout = 30000) {
      for await (const [line] of on(serial, "line", {signal:AbortSignal.timeout(timeout)})) {
        if (pattern.test(line)) return;
      }
    },
    send(command) {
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
  services = allServices, identity = adminIdentity, observePage, locale = "zh-CN", viewport,
} = {}) {
  const ca = await readFile(buildPath(identity, "server.crt"));
  const origin = "https://127.0.0.1:" + port;
  function check(path, method) {
    return new Promise((resolve, reject) => {
      const started = performance.now();
      let stage = "connecting";
      const req = request(origin + path, { method, ca, agent: false, timeout: 8000 }, response => {
        response.on("error", reject);
        response.once("end", () => {
          if (response.headers["www-authenticate"]) reject(new Error("unexpected authentication challenge"));
          else if (response.complete) resolve(response.statusCode);
          else reject(new Error("incomplete response"));
        });
        response.resume();
      });
      req.on("socket", socket => {
        socket.once("connect", () => { stage = "connected"; });
        socket.once("secureConnect", () => { stage = "TLS ready"; });
      });
      req.on("error", error => {
        const ms = Math.round(performance.now() - started);
        t.diagnostic(identity + " " + method + " " + path + " " + stage + " after " + ms + " ms");
        reject(error);
      });
      req.on("timeout", () => req.destroy(new Error("admin timeout")));
      req.end();
    });
  }
  assert.equal(await check("/", "GET"), 200);
  if (firstOnly) return;
  const key = certificate.publicKey.export({type:"spki",format:"der"});
  const pin = createHash("sha256").update(key).digest("base64");
  const { chromium } = createRequire(new URL("../../e2e/package.json",import.meta.url))("playwright-core");
  const browser = await chromium.launch({channel:"chrome",args:["--ignore-certificate-errors-spki-list="+pin]});
  t.after(() => browser.close());
  const page = await browser.newPage({locale, viewport});
  await observeDashboard(page);
  observePage?.(page);
  page.on("observation", feed => feed.on("frame", ({payload}) => {
    assert(!String(payload).includes('"password"'), "private field in subscription");
  }));
  async function openDashboard() {
    await page.goto(origin);
    await page.locator('#status[data-state="fresh"]').waitFor();
  }
  await Promise.all([!firmware && initialHealth(page, services), openDashboard()]);
  return page;
}

export async function secondAdmin(page) {
  const origin = new URL(page.url()).origin;
  const other = await page.context().browser().newPage({
    locale: "en-GB",
    viewport: { width:390, height:844 },
  });
  await observeDashboard(other);
  await other.goto(origin);
  await other.locator('html[lang=en] #status[data-state=fresh]').waitFor();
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
    const [subscription] = await Promise.all([next, navigate()]);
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
