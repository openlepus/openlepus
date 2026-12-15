import { gunzipSync, gzipSync } from "node:zlib";
import { existsSync } from "node:fs";
import { loopbackPort } from "./loopback.mjs";
import { createHash, randomBytes, X509Certificate } from "node:crypto";
import { request } from "node:https";
import { chromium } from "playwright-core";
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { once } from "node:events";
import { stat, mkdir, mkdtemp, open, readFile, rm, writeFile } from "node:fs/promises";
import { createInterface } from "node:readline";
import test from "node:test";
import { recover, watchWrites } from "./recovery.mjs";

const efiFirmware = process.env.OPENLEPUS_EFI;
const direct = process.env.OPENLEPUS_UBOOT;
assert(!(direct && efiFirmware));
const firmware = direct || efiFirmware;
const images = direct ? "_build/direct" : "_build/efi";
const browserInstall = direct && process.env.OPENLEPUS_BROWSER_INSTALL;
const quick = !firmware && process.env.OPENLEPUS_TEST_MODE === "quick";

function boot(t, dir, role, links, port, {rescuePort, radios} = {}) {
  const onboard = role === "router" && firmware;
  const args = ["-machine", onboard ? "virt,accel=tcg,acpi=off" : "virt,accel=tcg", "-cpu", "cortex-a57", "-m", onboard ? "512M" : "256M",
    "-nodefaults", "-no-user-config", "-display", "none", "-monitor", "none",
    "-serial", "stdio", "-device", "virtio-rng-device"];
  if (onboard) args.push("-bios", firmware);
  else args.push("-kernel", "_build/kernel/out/arch/arm64/boot/Image", "-initrd", role === "router" ? "_build/admin/router.cpio" : "_build/lab.cpio",
    "-append", "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init OPENLEPUS_STATION=verify OPENLEPUS_ROLE=" + role +
      (quick && role === "router" ? " OPENLEPUS_TRIAL=quick" : "") +
      (radios === undefined ? "" : " mac80211_hwsim.radios=" + radios));
  for (const [name, mac] of links) {
    const server = role === "router" ? "on" : "off";
    args.push("-netdev", `stream,id=${name},server=${server},addr.type=unix,addr.path=${dir}/${name}`,
      "-device", `virtio-net-device,netdev=${name},mac=52:54:00:00:${mac}`);
  }
  if (rescuePort) args.push("-netdev", "user,id=rescue,restrict=on,hostfwd=tcp:127.0.0.1:"+rescuePort+"-10.0.2.15:80",
    "-device","virtio-net-device,netdev=rescue,mac=52:54:00:00:03:01");
  if (role === "router") {
    const disk = dir + "/state.img";
    if (onboard && !existsSync(disk)) execFileSync("cp", ["--sparse=always", images+"/factory.img", disk]);
    if (!onboard) execFileSync("mkfs.ext4", ["-q", "-F", disk, "24M"]);
    args.push("-drive", "file=" + disk + ",format=raw,if=none,id=state", "-device", "virtio-blk-device,drive=state");
  }
  if (port !== undefined) args.push("-netdev", `user,id=host,restrict=on,hostfwd=tcp:127.0.0.1:${port}-10.0.2.15:443`,
    "-device", "virtio-net-device,netdev=host,mac=52:54:00:00:03:01");
  let phase = "cold";
  let started = performance.now();
  const marks = new Set();
  function mark(name) {
    if (role !== "router" || marks.has(name)) return;
    marks.add(name);
    t.diagnostic(`router ${phase} ${name} ${Math.round(performance.now() - started)} ms`);
  }
  const vm = spawn("qemu-system-aarch64", args, { stdio: ["pipe", "pipe", "inherit"] });
  const closed = once(vm, "close");
  async function stop() {
    vm.kill("SIGKILL");
    await closed;
  }
  t.after(stop);
  const serial = createInterface({input: vm.stdout});
  const lines = serial[Symbol.asyncIterator]();
  const tail = [];
  serial.on("line", line => {
    // Timestamp receipt, independent of how far the test has read the serial queue.
    if (line === "init: ready pid=1") mark("pid1");
    if (line.startsWith("OpenLepus OS  http://")) mark("http-listener");
    if (line.startsWith("routing ready ")) mark("routing");
    if (line === "station DHCP ready") mark("station-dhcp");
    if (process.env.LAB_TRACE) console.log(role, line);
    if (tail.length > 30) tail.shift();
    tail.push(line);
  });
  async function read(pattern) {
    for (;;) {
      const { value, done } = await lines.next();
      assert(!done, role + " exited: " + tail.join("\n"));
      const match = value.match(pattern);
      if (match) return match;
    }
  }
  return {
    mark,
    stop,
    send(command) {
      if (command === "reboot") {
        phase = "warm";
        marks.clear();
        started = performance.now();
      }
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

// Work on an offline copy of vda1, never mount a host device. ext4 changes
// its journal and mount counters, so compare file contents, not raw sectors.
async function seedData(dir) {
  const file = dir+"/data.ext4";
  const token = randomBytes(32).toString("hex");
  const image = dir+"/state.img";
  await writeFile(file,await region(image,1048576,16*1048576));
  await writeFile(dir+"/sample",token);
  execFileSync("debugfs",["-w","-R","write sample /history","data.ext4"],{cwd:dir,stdio:"pipe"});
  const disk = await open(image,"r+");
  try {
    const data = await readFile(file);
    assert.equal(data.length,16*1048576);
    assert.equal((await disk.write(data,0,data.length,1048576)).bytesWritten,data.length);
  } finally { await disk.close(); }
  const check = async () => {
    await writeFile(file,await region(image,1048576,16*1048576));
    assert.equal(execFileSync("debugfs",["-R","cat /history",file],{encoding:"utf8",stdio:"pipe"}),token);
  };
  await check();
  return check;
}

test((direct ? "U-Boot " : efiFirmware ? "EFI " : "") + "isolated IPv4 routing, authenticated subscriptions and recoverable settings", async t => {
  const dir = await mkdtemp("/tmp/openlepus-links-");
  try {
    let checkData;
    const rescuePort = browserInstall ? await loopbackPort() : undefined;
    if (browserInstall) {
      const disk = await open(dir+"/state.img","wx");
      await disk.truncate(145*1048576);
      await disk.close();
    } else if (direct) {
      execFileSync("cp",["--sparse=always",images+"/factory.img",dir+"/state.img"]);
      checkData = await seedData(dir);
    }
    const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]],undefined,{rescuePort});
    if (browserInstall) await recover(t,router,rescuePort,dir+"/state.img");
    if (direct) {
      await router.expect(/OpenLepus: booti slot A trial=0/);
      await router.expect(/init: ready pid=1/);
    } else if (efiFirmware) {
      await router.expect(/OpenLepus EFI: selected slot A/);
      await router.expect(/efi: EFI v[0-9]+[.][0-9]+/);
      await router.expect(/efi: .*INITRD=0x[0-9a-f]+/);
      await router.expect(/init: ready pid=1/);
    }
    await router.expect(/simulated radios ready/);
    if (direct) await router.expect(/persistent data mounted/);
    await router.expect(/routing ready/);
    const windows = await router.expect(/^trial windows wired=(\d+) wireless=(\d+)$/);
    assert.deepEqual(windows.slice(1).map(Number), quick ? [15, 6] : [30, 30]);
    t.diagnostic(windows[0]);
    const upstream = boot(t, dir, "upstream", [["wan","01:02"]]);
    await upstream.expect(/upstream ready, WAN management denied/);
    if (!firmware) await router.expect(/station mismatch rejected/);
    await router.expect(/station associated/);
    await router.expect(/station DHCP ready/);
    if (!firmware) await router.expect(/station management denied/);
    if (!firmware) await router.expect(/station source=192\.0\.2\.2/);
    const port = await loopbackPort();
    const client = boot(t, dir, "client", [["lan","02:02"]], port);
    const lease = await client.expect(/lease=10\.42\.0\.1(?:[0-4]\d|50) mask=255\.255\.255\.0 gateway=10\.42\.0\.1 dns=10\.42\.0\.1$/);
    t.diagnostic(lease[0]);
    const translated = /^probe source=192\.0\.2\.2$/;
    await client.expect(translated);
    const page = await admin(t,port);
    router.mark("dashboard");
    await page.locator('#wan-link[data-state="up"]').waitFor();
    assert.equal(await page.locator("#wan-ip").textContent(), "192.0.2.2/24");
    assert.equal(await page.locator("#lan-ip").textContent(), "10.42.0.1/24");
    assert.match(await page.locator("#leases").textContent(), /openlepus-client.*10\.42\.0\./);
    if (firmware) {
      if (process.env.OPENLEPUS_UPDATE) await updateSystem(t, page, router, dir+"/state.img");
      if (checkData) {
        await router.stop();
        await checkData();
      }
      return;
    }
    const initial = await page.locator("#lan-flow").textContent();
    const draft = "10.42.0.117";
    await page.locator("#set-first").evaluate((input, value) => { input.value = value; }, draft);
    await page.waitForFunction(value => document.getElementById("lan-flow").textContent !== value, initial);
    assert.equal(await page.locator("#set-first").inputValue(), draft);
    router.send("restart");
    await router.expect(/status=143/);
    await page.locator('#status[data-state="stale"]').waitFor();
    for (const id of ["apply", "confirm", "wifi-apply", "wifi-confirm"]) {
      assert(await page.locator("#"+id).isDisabled());
    }
    await client.expect(translated);
    await router.expect(/init: started pid=/);
    await page.locator('#status[data-state="fresh"]').waitFor();
    assert(await page.locator("#apply").isEnabled());
    assert.equal(await page.locator("#set-first").inputValue(), draft);
    await client.expect(translated);
    await mobileOverview(page);
    const en = await secondAdmin(page);
    await originOutage(t, page, en, upstream, client);
    await stalledController(t, page, en, router, client);
    await checkForms(page, en);
    await wireless(t, page, en);
    await page.setViewportSize({width:1280,height:800});
    await settings(page,router,client,en);
    await page.locator("#wifi-name").filter({hasText:"客厅-Lab"}).waitFor();
    await page.locator("#wifi-clients").filter({hasText:"已关联"}).waitFor();
    await page.screenshot({path:"_build/router.png",fullPage:true});
    upstream.send("poweroff");
    await page.locator('#wan-link[data-state="down"]').waitFor();
    await page.reload();
    await page.locator('html[lang="zh-CN"] #wan-link[data-state="down"]').waitFor();
    const offline = await secondAdmin(page);
    assert.equal(await page.locator("#wan-link").textContent(), "网关无响应");
    assert.equal(await offline.locator("#wifi-name").textContent(), "客厅-Lab");
    assert.equal(await page.locator("#wifi-name").textContent(), "客厅-Lab");
    assert.equal(await offline.locator("#wan-link").textContent(), "No gateway reply");
    assert(await offline.locator("#apply").isEnabled());
    assert.equal(await offline.locator("#controller").getAttribute("data-state"), "current");
    assert(await offline.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await offline.screenshot({path:"_build/network.png",fullPage:true});
    // A gateway loss alone still permits a real local trial.
    await page.locator("#wifi-toggle").click();
    await page.locator("#wifi-enabled").uncheck();
    const local = page.waitForResponse(r => r.url().endsWith("/wireless"));
    await page.locator("#wifi-apply").click();
    assert.equal((await local).status(), 202);
    await offline.locator("#wifi-confirm:enabled").waitFor();
    const down = await networkOnReload(offline);
    const radio = down.wireless;
    assert(radio.deadline > 0 && !radio.enabled);
    assert.equal(down.evidence.radio.state, "Disabled");
    assert.deepEqual(radio.stations, []);
    assert.equal(down.evidence.gateway_ping.result, "NoReply");
    assertFresh(down.evidence.sampled_at, down.evidence.gateway_ping.at);
    assert.equal(down.evidence.internet, "Unverified");
    assert.equal(down.online, false);
    // Terminate only the network owner. Do this last because PID 1
    // supervises the manager, not the owner.
    router.send("stop-owner");
    const [, pid] = await router.expect(/^init: stop-owner pid=(\d+)$/);
    await router.expect(new RegExp("^init: reaped pid=" + pid + " status=143$"));
    await readOnlyController(offline, "en");
    await readOnlyController(page, "zh-CN");
    const stopped = await networkOnReload(offline);
    assert.equal(stopped.controller, "Stale");
    assert.equal(stopped.wireless.deadline, radio.deadline);
    await rejectedChange(offline, "config", stopped.settings, "en");
    await rejectedChange(page, "wireless/confirm", radio.deadline, "zh-CN");
    t.diagnostic("The gateway outage left control available. Owner exit made both pages read-only.");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

// Check the public wire contract independently of the MoonBit decoder.
const radioServices = ["AccessPoint", "WirelessDhcpDns"];
const wiredServices = ["Forwarding", "LanDhcpDns", "ManagementProxy"];
const allServices = [...radioServices, ...wiredServices].sort();

if (!firmware) {
  for (const [radios, state] of [[0,"Absent"], [1,"Unknown"]]) {
    test("radio inventory with " + radios + " simulated radios preserves wired management", async t => {
      const dir = await mkdtemp("/tmp/openlepus-radio-");
      t.after(() => rm(dir, {recursive:true,force:true}));
      const router = boot(t,dir,"router",[["wan","01:01"],["lan","02:01"]],undefined,{radios});
      await router.expect(/routing ready/);
      const port = await loopbackPort();
      const client = boot(t,dir,"client",[["lan","02:02"]],port);
      await client.expect(/lease=10\.42\.0\..*gateway=10\.42\.0\.1/);
      await client.expect(/^relay ready$/);
      const page = await admin(t,port,wiredServices);
      const en = await secondAdmin(page);
      const network = await networkOnReload(en);
      const {radio, sampled_at} = network.evidence;
      assert.equal(network.controller, "Current");
      assert.equal(network.wireless, undefined);
      assert.equal(radio.source, "Inventory");
      assert.equal(radio.state, state);
      assert.equal(radio.stations_known, false);
      assertFresh(sampled_at, radio.at);
      assert.equal(network.leases.length, 1);
      for (const view of [page,en]) {
        await view.locator("#wifi-state[data-state="+state.toLowerCase()+"]").waitFor();
        assert.match(await view.locator("#wifi-when").textContent(), view === en ? /Radio inventory/ : /硬件清单/);
        assert.equal(await view.locator("#wifi-toggle").isHidden(), radios === 0);
        assert(await view.locator("#wifi-apply").isDisabled());
        assert(await view.locator("#apply").isEnabled());
        assert.equal(await view.locator("#lease-count").textContent(), "1");
      }
      t.diagnostic("Inventory " + state + " with DHCP and both dashboards available");
    });
  }
}

function assertFresh(sampled, at) {
  const age = BigInt(sampled) - BigInt(at);
  assert(age >= 0n && age < 6n, "unexpected age " + age);
}

async function initialHealth(page, services) {
  const socket = await page.waitForEvent("websocket", { timeout: 15000 });
  const { payload } = await socket.waitForEvent("framereceived", {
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

async function admin(t, port, services = allServices) {
  const ca = await readFile("_build/admin/server.crt");
  const password = (await readFile("_build/admin/password", "utf8")).trim();
  const origin = "https://127.0.0.1:" + port;
  function check(path, method, auth) {
    return new Promise((resolve, reject) => {
      const req = request(origin + path, { method, ca, auth, agent: false, timeout: 8000 }, response => {
        response.resume();
        resolve(response.statusCode);
      });
      req.on("error", reject);
      req.on("timeout", () => req.destroy(new Error("admin timeout")));
      req.end();
    });
  }
  assert.equal(await check("/api/v1/update", "POST"), 401);
  assert.equal(await check("/api/v1/system", "GET"), 401);
  assert.equal(await check("/api/v1/wireless", "POST"), 401);
  assert.equal(await check("/api/v1/config", "POST"), 401);
  assert.equal(await check("/", "GET", "admin:invalid"), 401);
  assert.equal(await check("/", "GET", "admin:" + password), 200);
  const key = new X509Certificate(ca).publicKey.export({type:"spki",format:"der"});
  const pin = createHash("sha256").update(key).digest("base64");
  const browser = await chromium.launch({channel:"chrome",args:["--ignore-certificate-errors-spki-list="+pin]});
  t.after(() => browser.close());
  const page = await browser.newPage({ locale: "zh-CN", httpCredentials:{username:"admin",password,origin}});
  page.on("websocket", socket => socket.on("framereceived", ({payload}) => {
    assert(!String(payload).includes('"password"'), "private field in subscription");
  }));
  await Promise.all([!firmware && initialHealth(page, services), page.goto(origin)]);
  await page.locator('#status[data-state="fresh"]').waitFor();
  return page;
}

async function secondAdmin(page) {
  const origin = new URL(page.url()).origin;
  const password = (await readFile("_build/admin/password","utf8")).trim();
  const other = await page.context().browser().newPage({
    locale: "en-GB", httpCredentials: { username:"admin", password, origin },
    viewport: { width:390, height:844 },
  });
  await other.goto(origin);
  await other.locator('html[lang=en] #status[data-state=fresh]').waitFor();
  return other;
}

async function localizedError(page, path, body, status, code, lang, message) {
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

async function subscriptionOnReload(page) {
  const next = page.waitForEvent("websocket").then(async socket => {
    const {payload} = await socket.waitForEvent("framereceived", {
      predicate: ({payload}) => JSON.parse(payload).type === "snapshot",
    });
    return {socket, data:JSON.parse(payload).data};
  });
  await page.reload();
  await page.locator("#status[data-state=fresh]").waitFor();
  return next;
}

async function networkOnReload(page) {
  return (await subscriptionOnReload(page)).data["network.status"];
}

async function originOutage(t, page, en, upstream, client) {
  upstream.send("pause-origin");
  await upstream.expect(/^init: pause-origin pid=/);
  await client.expect(/^probe failed$/);
  // Require another ping started after the failed HTTP request. A cached
  // result from before the outage cannot satisfy this check.
  const {socket, data} = await subscriptionOnReload(en);
  const start = BigInt(data["network.status"].evidence.sampled_at);
  const {payload} = await socket.waitForEvent("framereceived", {
    timeout:15000,
    predicate({payload}) {
      const ping = JSON.parse(payload).data?.["network.status"]?.evidence.gateway_ping;
      return ping && BigInt(ping.at) > start;
    },
  });
  const network = JSON.parse(payload).data["network.status"];
  const {sampled_at, gateway_ping, internet, radio, wired_dhcp_epoch} = network.evidence;
  assert.equal(network.controller, "Current");
  assert.equal(gateway_ping.target, network.settings.gateway);
  assertFresh(sampled_at, gateway_ping.at);
  assert.equal(gateway_ping.result, "Reply");
  assert.equal(internet, "Unverified");
  assert.equal(radio.source, "AccessPoint");
  assert.equal(radio.state, "Ready");
  assertFresh(sampled_at, radio.at);
  assert.equal(radio.stations_known, true);
  assert.equal(network.wireless.stations.length, 1);
  assert.equal(network.leases.length, 1);
  assert(BigInt(network.leases[0].expires) > BigInt(wired_dhcp_epoch));
  for (const view of [page,en]) {
    await view.locator("#wan-link[data-state=up]").waitFor();
    assert.equal(await view.locator("#gateway-target").textContent(), gateway_ping.target);
    assert.equal(await view.locator("#internet").textContent(), view === en ? "Internet access unverified" : "公网连通性未验证");
    for (const id of ["gateway-when","wifi-when","lease-when"]) {
      assert.equal(await view.locator("#"+id).getAttribute("data-state"), "fresh");
    }
    assert.equal(await view.locator("#wifi-state").getAttribute("data-state"), "up");
    assert((await view.locator("#wifi-clients").textContent()).includes(network.wireless.stations[0]));
    assert.equal(await view.locator("#lease-count").textContent(), "1");
    assert((await view.locator("#leases").textContent()).includes(network.leases[0].mac));
    assert(await view.locator("#apply").isEnabled());
  }
  await client.expect(/^probe failed$/);
  upstream.send("resume-origin");
  await upstream.expect(/^init: resume-origin pid=/);
  await client.expect(/^probe source=192\.0\.2\.2$/);
  t.diagnostic("HTTP unavailable between two failed client requests. A new gateway reply left internet access unverified.");
}

// Use the device clock. An idle network and a slow station join must both
// remain controllable for longer than the stalled-owner threshold.
async function sustainedControl(t, page, apply) {
  const {socket, data} = await subscriptionOnReload(page);
  const before = data["network.status"];
  assert.equal(before.controller, "Current");
  let start, now = Number(data["system.uptime"]);
  let network = before;
  const observed = socket.waitForEvent("framereceived", {
    timeout:25000,
    predicate({payload}) {
      const frame = JSON.parse(payload);
      assert.notEqual(frame.type, "unavailable");
      network = frame.data?.["network.status"] ?? network;
      now = Number(frame.data?.["system.uptime"] ?? now);
      assert.equal(network.controller, "Current");
      assert.deepEqual(network.settings, before.settings);
      if (apply && network.wireless_request !== "Apply") return false;
      if (apply) {
        assert.deepEqual(network.wireless.stations, []);
        assert.equal(network.evidence.radio.stations_known, false);
      }
      start ??= now;
      return now - start >= 11;
    },
  });
  await Promise.all([observed, apply?.()]);
  assert(await page.locator("#apply").isEnabled());
  t.diagnostic("Controller current for " + (now-start) + " s " + (apply ? "during radio activation" : "while idle"));
  return before;
}

async function readOnlyController(page, language) {
  const warning = page.locator("#controller[data-state=stale]");
  await warning.waitFor();
  assert.match(await warning.textContent(), language === "en" ? /Network controller not responding/ : /网络控制器未响应/);
  assert.equal(await page.locator("#status").getAttribute("data-state"), "fresh");
  assert(await page.locator("#live").isVisible());
  for (const id of ["apply","confirm","wifi-apply","wifi-confirm"]) {
    assert(await page.locator("#"+id).isDisabled());
  }
  for (const id of ["wan-link","wifi-state"]) {
    assert.equal(await page.locator("#"+id).getAttribute("data-state"), "unknown");
  }
}

function rejectedChange(page, path, body, lang) {
  return localizedError(page, path, body, 503, "controller_unavailable", lang,
    lang === "en" ? "Network controller unavailable. Try again when it responds." :
      "网络控制器暂不可用，请在恢复后重试。");
}

async function stalledController(t, page, en, router, client) {
  const draft = await page.locator("#set-first").inputValue();
  const before = await sustainedControl(t, en);
  const started = performance.now();
  router.send("pause-owner");
  await router.expect(/^init: pause-owner pid=/);
  for (const view of [page, en]) {
    await view.locator("#gateway-when[data-state=expired]").waitFor();
    await view.locator("#wifi-when[data-state=expired]").waitFor();
    assert.equal(await view.locator("#controller").getAttribute("data-state"), "current");
    assert.equal(await view.locator("#wan-link").getAttribute("data-state"), "unknown");
    assert.equal(await view.locator("#wifi-state").getAttribute("data-state"), "unknown");
    assert(await view.locator("#apply").isEnabled());
  }
  await Promise.all([readOnlyController(page, "zh-CN"), readOnlyController(en, "en")]);
  t.diagnostic("Stalled owner detected on both pages in " + Math.round(performance.now()-started) + " ms");
  await client.expect(/^probe source=192\.0\.2\.2$/);
  const updated = await page.locator("#updated").textContent();
  await page.waitForFunction(old => document.getElementById("updated").textContent !== old, updated);
  const stale = await networkOnReload(en);
  assert.equal(stale.controller, "Stale");
  assert.equal(stale.online, false);
  assert.equal(stale.evidence.radio.stations_known, false);
  assert.deepEqual(stale.wireless.stations, []);
  assert(BigInt(stale.evidence.sampled_at) - BigInt(stale.evidence.gateway_ping.at) >= 6n);
  assert.deepEqual(stale.settings, before.settings);
  await readOnlyController(en, "en");
  await rejectedChange(page, "config", {...before.settings, first:"10.42.0.120"}, "zh-CN");
  await rejectedChange(en, "wireless", {ssid:"Not queued", enabled:true, password:""}, "en");
  // Reconstruct the same records in a new manager with the owner still
  // suspended. Restarting the reader must never renew the probe timestamps.
  router.send("restart");
  await router.expect(/status=143/);
  await router.expect(/init: started pid=/);
  await Promise.all([readOnlyController(page, "zh-CN"), readOnlyController(en, "en")]);
  const restarted = await networkOnReload(en);
  assert.equal(restarted.controller, "Stale");
  assert.deepEqual(restarted.evidence.gateway_ping, stale.evidence.gateway_ping);
  assert.deepEqual(restarted.evidence.radio, stale.evidence.radio);
  assert.equal(restarted.online, false);
  assert.equal(await page.locator("#set-first").inputValue(), draft);
  router.send("resume-owner");
  await router.expect(/^init: resume-owner pid=/);
  await page.locator("#apply:enabled").waitFor({state:"attached"});
  await en.locator("#wifi-apply:enabled").waitFor({state:"attached"});
  const after = await networkOnReload(en);
  assert.equal(after.controller, "Current");
  assert.deepEqual(after.settings, before.settings);
  assert.equal(after.wireless.ssid, before.wireless.ssid);
  assert.equal(after.wired_request, undefined);
  assert.equal(after.wireless_request, undefined);
  assert.equal(await page.locator("#set-first").inputValue(), draft);
}

async function checkForms(page, en) {
  const invalid = {wan:"192.0.2.2",gateway:"192.0.2.1",lan:"10.42.0.1",
    first:"10.42.0.1",last:"10.42.0.8",allow_http:true};
  await localizedError(page, "wireless", {enabled:true,ssid:"",password:""}, 422,
    "ssid_invalid", "zh-CN", "网络名称须为 1 至 32 个 UTF-8 字节，不能包含控制字符");
  for (const [view, lang, conflict, password, expired] of [
    [page, "zh-CN", "地址池不能包含管理地址", "密码须为 8 至 63 个可打印的英文字符，不含双引号或反斜杠", "本次试用已失效"],
    [en, "en", "The DHCP pool cannot include the management address.", "Use 8–63 printable ASCII characters without double quotes or backslashes.", "This trial has expired."],
  ]) {
    await localizedError(view, "config", invalid, 422, "pool_conflict", lang, conflict);
    await localizedError(view, "wireless", {enabled:true,ssid:"demo",password:"short"}, 422, "password_invalid", lang, password);
    await localizedError(view, "confirm", 0, 409, "trial_expired", lang, expired);
    await view.locator("#wired-toggle").click();
    await view.locator("#set-first").fill(invalid.first);
    await view.locator("#apply").click();
    assert.equal(await view.locator("#result").textContent(), conflict);
    await view.locator("#wired-toggle").click();
    await view.locator("#wifi-toggle").click();
    await view.locator("#wifi-password").fill("short");
    await view.locator("#wifi-apply").click();
    assert.equal(await view.locator("#wifi-result").textContent(), password);
    await view.locator("#wifi-password").fill("");
    assert(await view.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  }
  await en.evaluate(() => scrollTo(0,0));
  await en.screenshot({path:"_build/wireless-en.png",fullPage:true});
  await en.setViewportSize({width:1280,height:800});
  assert(await en.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await en.screenshot({path:"_build/desktop-en.png",fullPage:true});
  await en.setViewportSize({width:390,height:844});
}

// Hold the real confirmation until after rollback to exercise the expired response in both UIs.
async function delayedConfirmation(view) {
  let release;
  const held = new Promise(resolve => { release = resolve; });
  await view.route("**/api/v1/wireless/confirm", route => release(route), { times:1 });
  await view.locator("#wifi-confirm").click();
  let timer;
  try {
    return await Promise.race([held, new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error("Missing wireless confirmation")), 5000);
    })]);
  } finally { clearTimeout(timer); }
}

async function switchDuringTrial(view) {
  let network;
  const read = ws => ws.on("framereceived", ({payload}) => {
    const sample = JSON.parse(payload).data?.["network.status"];
    if (sample) network = sample;
  });
  view.on("websocket", read);
  const writes = [];
  const record = request => { if (request.method() === "POST") writes.push(request.url()); };
  view.on("request", record);
  await view.reload();
  await view.locator("#result").filter({hasText:"Trial"}).waitFor();
  assert(network.deadline > 0);
  // Wired checks pause while the trial owns those resources. Radio checks continue.
  assert.deepEqual(network.health.map(s => s.service).sort(), radioServices);
  const original = network.deadline;
  network = undefined;
  await view.locator("#language").click();
  await view.locator('html[lang="zh-CN"] #result').filter({hasText:"试用中"}).waitFor();
  assert.equal(network.deadline, original);
  assert.deepEqual(writes, []);
  view.off("websocket", read);
  view.off("request", record);
}

async function settings(page, router, client, en) {
  const fill = (id, value) => page.locator("#set-" + id).fill(value);
  const apply = () => page.locator("#apply").click();
  const first = "10.42.0.1/24", second = "10.42.1.1/24";
  const observed = value => page.waitForFunction(ip =>
    document.getElementById("lan-ip").textContent === ip &&
    document.getElementById("status").dataset.state === "fresh", value);
  await observed(first);
  await page.locator("#wired-toggle").click();
  async function change() {
    await fill("wan","192.0.2.3");
    await fill("lan","10.42.1.1");
    await fill("first","10.42.1.30");
    await fill("last","10.42.1.39");
    const response = page.waitForResponse(r => r.url().endsWith("/config"));
    await apply();
    const applied = await response;
    assert.equal(applied.headers()["x-openlepus-code"],"switching");
    assert.deepEqual(JSON.parse(applied.headers()["x-openlepus-params"]), {address:"10.42.1.1",seconds:"30"});
    await router.expect(/settings pending/);
    await client.expect(/lease=10\.42\.1\.3\d .*gateway=10\.42\.1\.1/);
    await observed(second);
  }
  await page.locator("#set-http").uncheck();
  await change();
  await client.expect(/192\.0\.2\.1.*Connection refused/);
  await router.expect(/^station source=192\.0\.2\.3$/);
  const trial = await networkOnReload(en);
  assert(trial.deadline > 0);
  router.send("pause-owner");
  await router.expect(/^init: pause-owner pid=/);
  await readOnlyController(page, "zh-CN");
  await page.locator("#wired-review").waitFor();
  await rejectedChange(page, "confirm", trial.deadline, "zh-CN");
  const writes = [];
  const record = request => { if (request.method() === "POST") writes.push(request.url()); };
  en.on("request", record);
  router.send("restart");
  await router.expect(/init: started pid=/);
  const again = await networkOnReload(en);
  assert.equal(again.controller, "Stale");
  assert.equal(again.deadline, trial.deadline);
  await readOnlyController(en, "en");
  await en.locator("#wired-remaining").filter({hasText:/^0 s$/}).waitFor({timeout:45000});
  assert(await en.locator("#confirm").isDisabled());
  const expired = await networkOnReload(en);
  assert.equal(expired.deadline, trial.deadline);
  assert.equal(expired.controller, "Stale");
  assert.equal(await en.locator("#wired-remaining").textContent(), "0 s");
  router.send("resume-owner");
  await router.expect(/settings restored/);
  await observed(first);
  en.off("request", record);
  assert.deepEqual(writes, []);
  await client.expect(/^probe source=192\.0\.2\.2$/);
  await change();
  await switchDuringTrial(en);
  await client.expect(/^probe source=192\.0\.2\.3$/);
  await page.locator("#confirm").click();
  await router.expect(/settings committed/);
  await page.waitForFunction(() => document.getElementById("confirm").disabled);
  router.send("reboot");
  // QEMU 8.2 can spend over a minute unpacking the router initramfs on warm reset.
  await router.expect(/init: ready pid=1/, 240000);
  await router.expect(/routing ready/);
  await router.expect(/station DHCP ready/);
  await client.expect(/^probe source=192\.0\.2\.3$/);
  await page.reload();
  await observed(second);
  router.mark("dashboard");
  assert.equal(await page.locator("#set-first").inputValue(),"10.42.1.30");
  assert.equal(await page.locator("#wan-ip").textContent(),"192.0.2.3/24");
}

async function mobileOverview(page) {
  await page.locator("#wifi-clients").filter({hasText:"已关联"}).waitFor();
  await page.waitForFunction(() =>
    Number(document.getElementById("traffic-plot").dataset.points) >= 2);
  assert(await page.locator("#download-line").getAttribute("d"));
  assert(await page.locator("#upload-line").getAttribute("d"));
  for (const width of [320, 390, 640, 800]) {
    await page.setViewportSize({width, height:844});
    await page.evaluate(() => scrollTo(0,0));
    const layout = await page.evaluate(() => {
      const rect = selector => document.querySelector(selector).getBoundingClientRect();
      return {
        fits: document.documentElement.scrollWidth <= innerWidth,
        paired: rect("#wan-ip").top === rect("#lan-ip").top,
        gutter: rect("#leases").left,
        network: rect("#wifi-toggle").bottom,
        toolbar: rect("#theme").width,
        chart: rect("#traffic-plot").left,
      };
    });
    assert(layout.fits && layout.paired && layout.gutter <= 16 &&
      layout.gutter === layout.chart && layout.toolbar >= 44 && layout.network <= 844,
      "Compact layout at " + width + "px: " + JSON.stringify(layout));
    for (const name of ["wifi", "wired"]) {
      const button = page.locator("#" + name + "-toggle");
      const editor = page.locator("#" + name + "-editor");
      assert.equal(await editor.isVisible(), false);
      await button.click();
      assert.equal(await button.getAttribute("aria-expanded"), "true");
      assert(await editor.isVisible());
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      await button.click();
      assert.equal(await button.getAttribute("aria-expanded"), "false");
    }
  }
  await page.setViewportSize({width:390,height:844});
  await page.locator("#resources summary").click();
  await page.waitForFunction(() => document.getElementById("total").hasAttribute("data-bytes"));
  await page.locator("#resources summary").click();
  assert(await page.locator("#total").isHidden());
}

async function wireless(t, page, en) {
  const enabled = page.locator("#wifi-enabled");
  const apply = page.locator("#wifi-apply");
  const confirm = page.locator("#wifi-confirm");
  const password = page.locator("#wifi-password");
  const clients = page.locator("#wifi-clients");
  const result = page.locator("#wifi-result");
  await clients.filter({hasText:"已关联"}).waitFor();
  assert.equal(await password.inputValue(), "");
  await enabled.uncheck();
  await apply.click();
  await page.locator("#wifi-state").filter({hasText:"已停用"}).waitFor();
  assert.equal(await clients.textContent(),"暂无关联设备");
  assert(await confirm.isVisible());
  await page.locator("#wifi-review").click();
  assert(await confirm.evaluate(node => node === document.activeElement));
  await en.locator("#wifi-state").filter({hasText:"Disabled"}).waitFor();
  const delayed = await Promise.all([page, en].map(delayedConfirmation));
  assert.equal(await page.locator("#wifi-toggle").isVisible(), false);
  await result.filter({hasText:"已恢复原无线设置"}).waitFor({timeout:65000});
  await en.locator("#wifi-result").filter({hasText:"Previous wireless settings restored."}).waitFor();
  // The management service serializes writes. Release one request at a time.
  await delayed[0].continue();
  await result.filter({hasText:"本次试用已失效"}).waitFor();
  await delayed[1].continue();
  await en.locator("#wifi-result").filter({hasText:"This trial has expired."}).waitFor();
  await clients.filter({hasText:"已关联"}).waitFor();
  assert(await enabled.isChecked());
  await enabled.uncheck();
  await apply.click();
  await page.locator("#wifi-state").filter({hasText:"已停用"}).waitFor();
  await en.locator("#wifi-state").filter({hasText:"Disabled"}).waitFor();
  const saving = en.waitForResponse(r => r.url().endsWith("/wireless/confirm"));
  // The device can publish the committed state before the HTTP acknowledgement.
  // Hold the response to exercise that ordering on a real second operator.
  await en.evaluate(() => {
    const original = window.fetch;
    const delay = new Promise(resolve => { window.releaseAck = resolve; });
    window.fetch = async (...args) => {
      const response = await original(...args);
      if (response.url.endsWith("/wireless/confirm")) {
        window.fetch = original;
        const text = await response.text();
        response.text = async () => {
          await delay;
          window.ackRead = true;
          return text;
        };
      }
      return response;
    };
  });
  await en.locator("#wifi-confirm").click();
  const saved = await saving;
  assert.equal(saved.status(),202);
  assert.equal(saved.headers()["x-openlepus-code"], "saving");
  assert.equal(await saved.text(),"Saving…");
  await result.filter({hasText:"无线设置已保存"}).waitFor();
  await en.locator("#wifi-result").filter({hasText:"Wireless settings saved."}).waitFor();
  await en.evaluate(() => window.releaseAck());
  await en.waitForFunction(() => window.ackRead);
  assert.equal(await en.locator("#wifi-result").textContent(), "Wireless settings saved.");
  await enabled.check();
  const secret = randomBytes(16).toString("hex");
  await page.locator("#wifi-ssid").fill("客厅-Lab");
  await password.fill(secret);
  await sustainedControl(t, en, () => apply.click());
  await page.locator("#wifi-name").filter({hasText:"客厅-Lab"}).waitFor();
  await clients.filter({hasText:"已关联"}).waitFor();
  assert.equal(await password.inputValue(), "");
  const savingZh = page.waitForResponse(r => r.url().endsWith("/wireless/confirm"));
  await confirm.click();
  const savedZh = await savingZh;
  assert.equal(savedZh.status(),202);
  assert.equal(savedZh.headers()["x-openlepus-code"], "saving");
  assert.equal(await savedZh.text(),"正在保存");
  await en.locator("#wifi-name").filter({hasText:"客厅-Lab"}).waitFor();
  await result.filter({hasText:"无线设置已保存"}).waitFor();
}

// Hold the TLS request open until the guest has flushed the first block.
// A proxy or application staging the entire request would deadlock here.
async function interruptUpdate(page, en, router, image, upload) {
  const bytes = await readFile(images+"/test-2.olup");
  const block = 131072;
  const prefix = 768 + 32 * Math.ceil((bytes.length - 768) / (block + 32));
  const origin = new URL(page.url()).origin;
  const auth = "admin:" + (await readFile("_build/admin/password","utf8")).trim();
  const ca = await readFile("_build/admin/server.crt");
  const records = await region(image,4096,1536);
  const base = 97*1048576;
  const untouched = await region(image,base+block,block);
  const start = () => request(origin+"/api/v1/update", {
    method:"POST", auth, ca, agent:false,
    headers:{Origin:origin,"Content-Type":"application/octet-stream","Content-Length":bytes.length},
  });
  async function reject() {
    const corrupted = start();
    const response = once(corrupted,"response");
    corrupted.end(bytes);
    const [result] = await response;
    result.resume();
    assert.equal(result.statusCode,422);
  }
  const first = await region(image,base,block);
  bytes[0] ^= 1;
  await reject();
  assert((await region(image,base,block)).equals(first));
  bytes[0] ^= 1;
  // Hold the local header read across another operator's device write.
  // The preview belongs to this page, even when submission is disabled.
  await page.locator("#bundle:enabled").waitFor({state:"attached"});
  await page.evaluate(() => {
    const read = Blob.prototype.arrayBuffer;
    Blob.prototype.arrayBuffer = function() {
      Blob.prototype.arrayBuffer = read;
      return new Promise((resolve,reject) => {
        window.finishPreview = () => read.call(this).then(resolve,reject);
      });
    };
  });
  await page.locator("#bundle").setInputFiles(images+"/test-2.olup");
  await page.waitForFunction(() => !!window.finishPreview);
  assert.equal(await page.locator("#image-info").textContent(),"");
  const req = start();
  try {
    const received = once(req,"response").then(([r])=>assert.fail("early status "+r.statusCode));
    req.write(bytes.subarray(0,prefix+block+8192));
    await Promise.race([received, router.expect(/update: first block durable/)]);
    assert((await region(image,base,block)).equals(bytes.subarray(prefix,prefix+block)));
    await page.locator("#maintenance").filter({hasText:"正在写入系统镜像"}).waitFor();
    await en.locator("#maintenance").filter({hasText:"Writing system image"}).waitFor();
    assert(await page.locator("#bundle").isDisabled());
    await page.evaluate(() => window.finishPreview());
    await page.locator("#image-info").filter({hasText:"virt-a64 · test-2"}).waitFor({timeout:3000});
    // A late subscriber gets the current device state before the next block.
    await en.reload();
    await en.locator("#maintenance").filter({hasText:"Writing system image"}).waitFor();
    for (const view of [page, en]) {
      assert(await view.locator("#write-progress").isVisible());
      for (const id of ["apply","wifi-apply","install","bundle","show-reset","do-reset"]) {
        assert(await view.locator("#"+id).isDisabled(), id+" while writing");
      }
    }
    // Service admission is independent of disabled controls.
    assert.equal(await page.evaluate(async () => (await fetch("/api/v1/update", {
      method:"POST", headers:{"Content-Type":"application/octet-stream"},body:"bad",
    })).status),409);
  } finally {
    req.destroy();
  }
  for (const view of [page, en]) {
    await view.locator("#install:enabled").waitFor({state:"attached"});
    assert.equal(await view.locator("#maintenance").textContent(), "");
    assert(await view.locator("#apply").isEnabled());
  }
  assert.equal(await upload(),422);
  bytes[prefix+block] ^= 1;
  await reject();
  assert((await region(image,base+block,block)).equals(untouched));
  assert((await region(image,4096,1536)).equals(records));
}

async function expectUpdatedSlot(router, trial) {
  if (direct) {
    await router.expect(new RegExp("booti slot B trial=" + trial));
  } else {
    await router.expect(/OpenLepus EFI: selected slot B/);
  }
  // Check what Linux received as well as the firmware's selection.
  const [, command] = await router.expect(/Kernel command line: (.*)/);
  const args = command.split(/\s+/);
  assert(args.includes("OPENLEPUS_SLOT=B"));
  assert(args.includes("OPENLEPUS_TRY=" + trial));
  await router.expect(/routing ready/);
}

async function updateSystem(t, page, router, image, initial="factory · A · 已确认") {
  const version = value => page.waitForFunction(expected =>
    document.getElementById("release").textContent === expected, value, {timeout:60000});
  await version(initial);
  const en = await secondAdmin(page);
  await en.locator("#update-toggle").click();
  await en.locator("#release").filter({hasText: initial.includes(" · R · ") ? "Recovery" : "Confirmed"}).waitFor();
  await en.locator("#show-reset").click();
  await en.locator("#do-reset").click();
  await en.locator("#update-result").filter({hasText:"Enter RESET to confirm."}).waitFor();
  await localizedError(en, "reset", "reset", 422, "reset_token", "en", "Enter RESET to confirm.");
  await localizedError(page, "reset", "reset", 422, "reset_token", "zh-CN", "请输入 RESET 确认");
  await en.locator("#cancel-reset").click();
  assert(await en.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await page.setViewportSize({width:390,height:844});
  await page.locator("#update-toggle").click();
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await page.setViewportSize({width:1280,height:800});
  const install = async (file, view = page) => {
    await view.locator("#bundle:enabled").waitFor({state:"attached"});
    await view.locator("#bundle").setInputFiles(file);
    if (direct && typeof file==="string") await view.getByText(/virt-a64 · test-2/).waitFor();
    const status = view.waitForResponse(r => r.url().endsWith("/api/v1/update"), {timeout:120000});
    await view.locator("#install").click();
    const result = await status;
    if (result.status() === 422) {
      const message = view === page ? "机型、签名或镜像内容不正确" : "Invalid device model, signature or image.";
      assert.equal(result.headers()["x-openlepus-code"], "update_invalid");
      assert.equal(await result.text(), message);
      await view.locator("#update-result").filter({hasText:message}).waitFor();
    }
    return result.status();
  };
  if (direct) {
    // Preview does not upload or authorize a write.
    await page.locator("#bundle").setInputFiles(images+"/test-2.olup");
    await page.locator("#image-info").filter({hasText:"virt-a64 · test-2"}).waitFor();
  }
  const small = Buffer.alloc(1536);
  small.write("OLST");
  small.writeUInt32LE(512,4);
  small.writeUInt32LE(512,8);
  small.write("other-hw",12);
  small.write("MZ",512);
  const signature = execFileSync("openssl",["dgst","-sha256","-sign",images+"/signing.pem"],{input:small});
  const upload = view => install({name:"bad.olst",mimeType:"application/octet-stream",buffer:Buffer.concat([signature,small])}, view);
  if (browserInstall) {
    await page.route("**/api/v1/update",route=>route.abort(),{times:1});
    await page.locator("#bundle").setInputFiles({name:"interrupted.olst",mimeType:"application/octet-stream",buffer:small});
    await page.locator("#install").click();
    await page.getByText("连接中断，请检查系统版本").waitFor();
    await page.locator("#install:enabled").waitFor();
  }
  assert.equal(await upload(),422);
  assert.equal(await upload(en),422);
  assert.equal(await en.locator("#filename").textContent(), "bad.olst");
  small.write("virt-a64",12);
  assert.equal(await upload(),422);
  if (direct) await interruptUpdate(page, en, router, image, upload);
  await en.close();
  const checkWrites = await watchWrites(t, page.locator("#maintenance"));
  assert.equal(await install(images+(direct ? "/test-2.olup" : "/test-2.olst")),202);
  await checkWrites();
  if (direct) {
    const peak = await router.expect(/update: verified (\d+) bytes VmHWM:\s+(\d+) kB/);
    t.diagnostic(peak[0]);
    assert.equal(Number(peak[1]),(await stat(images+"/test-2.olup")).size);
    // Regression ceiling for this isolated guest, including the whole dashboard.
    assert(Number(peak[2]) > 0 && Number(peak[2]) < 12 * 1024);
  }
  await expectUpdatedSlot(router, 1);
  await version("test-2 · B · 试用中");
  assert(await page.locator("#update-review").isVisible());
  for (const id of ["apply","wifi-apply","install","show-reset"]) {
    assert(await page.locator("#"+id).isDisabled(), id+" during system trial");
  }
  assert.equal(await page.evaluate(async () => (await fetch("/api/v1/config", {
    method:"POST",headers:{"Content-Type":"application/json"},body:"{}",
  })).status),409);
  await page.locator("#accept").click();
  await version("test-2 · B · 已确认");
  // The network can forward packets before the management service is up.
  // Establish a new, live subscription before checking a fresh page load.
  const stale = page.locator('#status[data-state="stale"]').waitFor();
  router.send("reboot");
  await stale;
  await expectUpdatedSlot(router, 0);
  await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
  await version("test-2 · B · 已确认");
  assert.equal((await page.reload()).status(),200);
  await version("test-2 · B · 已确认");
}

// Reproduce disk states at independent power boundaries, before QEMU opens the copy.
const faults = ["interrupted","invalid","unavailable"];
if (direct) faults.push("reset","bad request","archive");
if (firmware && process.env.OPENLEPUS_UPDATE) for (const fault of faults) {
  test((direct ? "U-Boot" : "EFI") + " fallback after " + fault, async t => {
    const dir = await mkdtemp("/tmp/openlepus-boot-");
    t.after(() => rm(dir, {recursive:true,force:true}));
    const image = dir + "/state.img";
    execFileSync("cp", ["--sparse=always", images+"/factory.img", image]);
    const disk = await open(image,"r+");
    await seedSettings(dir,disk);
    let payload = (await readFile(images+"/test-2.olst")).subarray(256);
    if (fault === "archive") payload[payload.length-1] ^= 1;
    if (fault === "invalid") payload.fill(0,512,1024);
    if (fault === "unavailable") {
      // Leave PID 1 running, but remove the management executable from newc.
      const offset = 512 + Math.ceil(payload.readUInt32LE(4)/512)*512;
      const archive = gunzipSync(payload.subarray(offset));
      let pos = 0;
      while (true) {
        assert.equal(archive.toString("ascii",pos,pos+6),"070701");
        const field = i => parseInt(archive.toString("ascii",pos+i,pos+i+8),16);
        const name = archive.toString("ascii",pos+110,pos+109+field(94));
        if (name === "router") {
          archive.write("absent",pos+110);
          break;
        }
        assert.notEqual(name,"TRAILER!!!");
        pos = ((pos+110+field(94)+3)&~3) + ((field(54)+3)&~3);
      }
      const gzip = gzipSync(archive,{level:1});
      const size = Math.ceil(gzip.length/512)*512;
      payload = Buffer.concat([payload.subarray(0,offset),gzip,Buffer.alloc(size-gzip.length)]);
      payload.writeUInt32LE(size,8);
      if (direct) createHash("sha256").update(payload.subarray(offset)).digest().copy(payload,64);
    }
    await disk.write(payload,0,fault==="interrupted" ? 4096 : payload.length,97*1048576);
    if (fault==="reset") {
      await disk.write("BOK!",8*512);
      await disk.write("AOK!",9*512);
    } else if (fault!=="interrupted") {
      await disk.write(fault==="bad request" ? "XOK!" : "BOK!",9*512);
    }
    await disk.sync();
    await disk.close();
    const checkData = direct ? await seedData(dir) : null;
    const start = () => boot(t,dir,"router",[["wan","01:01"],["lan","02:01"]]);
    let router = start();
    if (fault==="reset") {
      await router.expect(/booti slot A trial=1/);
      await router.expect(/routing ready/);
      await router.stop();
      router = start();
    } else if (fault!=="interrupted" && fault!=="bad request") {
      await router.expect(direct ? /checking slot B trial=1/ : /OpenLepus EFI: selected slot B/);
    }
    if (fault==="unavailable") {
      await router.expect(/init: reaped .*status=127/);
      await router.expect(/init: unconfirmed trial expired/,120000);
    }
    if (direct) await router.expect(fault==="reset" ? /booti slot B trial=0/ : /booti slot A trial=0/);
    else await router.expect(/OpenLepus EFI: selected slot A/);
    await router.expect(/routing ready/);
    const client = boot(t,dir,"client",[["lan","02:02"]],0);
    await client.expect(/gateway=10\.42\.7\.1 /);
    const check = await open(image,"r");
    const record = Buffer.alloc(4);
    await check.read(record,0,4,9*512);
    await check.close();
    assert.equal(record.readUInt32LE(),0);
    if (checkData) {
      await router.stop();
      await checkData();
    }
  });
}

async function region(image,offset,length) {
  const file = await open(image,"r");
  try {
    const data = Buffer.alloc(length);
    assert.equal((await file.read(data,0,length,offset)).bytesRead,length);
    return data;
  } finally {
    await file.close();
  }
}

// Saved LAN is observable via DHCP after rollback. For factory reset keep
// the login address stable, but change the lease range and wireless name.
async function seedSettings(dir,disk,reset=false) {
  await mkdir(dir+"/seed");
  if (reset) {
    await writeFile(dir+"/seed/wireless",JSON.stringify({
      enabled:true,ssid:"Before-Reset",password:randomBytes(16).toString("hex"),
    }));
  }
  const subnet = reset ? "10.42.0." : "10.42.7.";
  await writeFile(dir+"/seed/settings",JSON.stringify({
    wan:"192.0.2.2",gateway:"192.0.2.1",lan:subnet+"1",first:subnet+"100",
    last:subnet+(reset?"149":"150"),allow_http:true,
  }));
  execFileSync("mkfs.ext4",["-q","-F","-d",dir+"/seed",dir+"/settings","32M"]);
  await disk.write(await readFile(dir+"/settings"),0,32*1048576,17*1048576);
}

async function deviceData(image) {
  const identity = await region(image,65536,65536);
  assert(identity.includes("etc/device-id"));
  assert(identity.includes("sim-radio-v1"));
  const hash = createHash("sha256").update(identity);
  if (efiFirmware) hash.update(await region(image,145*1048576,48*1048576));
  return hash.digest("hex");
}

async function systemSlots(image) {
  const hash = createHash("sha256");
  for (const offset of [49,97]) hash.update(await region(image,offset*1048576,48*1048576));
  return hash.digest("hex");
}

const recoveryActions = direct ? ["reset","rescue"] : ["repair","reset","rescue"];
if (firmware && process.env.OPENLEPUS_RECOVERY) for (const action of recoveryActions) {
  const names = {reset:"factory reset",rescue:"one-shot Rescue",repair:"repair"};
  test((direct ? "U-Boot " : "EFI ") + names[action], async t => {
    const dir = await mkdtemp("/tmp/openlepus-board-");
    t.after(() => rm(dir,{recursive:true,force:true}));
    const image = dir + "/state.img";
    const factory = images+"/factory.img";
    if (action === "rescue" && efiFirmware) {
      execFileSync("tools/efi-rescue-slot.sh",[factory,image]);
    } else {
      execFileSync("cp",["--sparse=always",factory,image]);
    }
    const disk = await open(image,"r+");
    if (action==="repair") {
      for (const slot of [49,97]) await disk.write(Buffer.alloc(512),0,512,slot*1048576);
    }
    if (action==="reset") await seedSettings(dir,disk,true);
    if (action==="rescue" && direct) await disk.write("ROK!",9*512);
    await disk.close();
    const before = await deviceData(image);
    const slots = action==="repair" ? null : await systemSlots(image);
    const checkData = direct ? await seedData(dir) : null;
    const start = () => boot(t,dir,"router",[["wan","01:01"],["lan","02:01"]]);
    const confirmed = direct ? /booti slot A trial=0/ : /selected slot A/;
    let router = start();
    if (action==="rescue") {
      if (direct) {
        await router.expect(/booting embedded Rescue EFI/);
        await router.expect(/lwIP listening/);
        await router.stop();
        router = start();
      } else {
        await router.expect(/selected slot R/);
        await router.expect(/routing ready/);
        router.send("reboot");
      }
      await router.expect(confirmed);
      await router.expect(/routing ready/);
      assert.deepEqual(await region(image,9*512,512),Buffer.alloc(512));
      assert.equal(await deviceData(image),before);
      assert.equal(await systemSlots(image),slots);
      if (checkData) {
        await router.stop();
        await checkData();
      }
      return;
    }
    await router.expect(action==="reset" ? confirmed : /selected slot R/);
    await router.expect(/routing ready/);
    const upstream = boot(t,dir,"upstream",[["wan","01:02"]]);
    await upstream.expect(/upstream ready/);
    const port = await loopbackPort();
    const client = boot(t,dir,"client",[["lan","02:02"]],port);
    await client.expect(/probe source=192/);
    const page = await admin(t,port);
    if (action==="repair") {
      await updateSystem(t, page, router, image, "factory · R · 恢复模式");
    } else {
      await page.locator("#wifi-name").filter({hasText:"Before-Reset"}).waitFor();
      assert.equal(await page.locator("#set-last").inputValue(),"10.42.0.149");
      await page.locator("#update-toggle").click();
      await page.locator("#show-reset").click();
      await page.locator("#do-reset").click();
      await page.locator("#update-result").filter({hasText:"请输入 RESET"}).waitFor();
      await page.locator("#reset-text").fill("RESET");
      await page.locator("#do-reset").click();
      await router.expect(confirmed);
      await router.expect(/factory reset complete/);
      await router.expect(/routing ready/);
      await page.locator("#wifi-name").filter({hasText:"OpenLepus-Lab"}).waitFor();
      assert.equal(await page.locator("#set-last").inputValue(),"10.42.0.150");
      assert.equal(await page.locator("#release").textContent(),"factory · A · 已确认");
      assert.equal(await systemSlots(image),slots);
    }
    assert.equal(await deviceData(image),before);
    if (checkData) {
      await router.stop();
      await checkData();
    }
  });
}

if (direct) for (const fault of ["large","partition","marker","selector","both slots"]) {
  test("U-Boot Rescue after "+fault, async t => {
    const dir = await mkdtemp("/tmp/openlepus-direct-");
    t.after(() => rm(dir,{recursive:true,force:true}));
    const image = dir+"/state.img";
    execFileSync("cp",["--sparse=always",images+"/factory.img",image]);
    const disk = await open(image,"r+");
    try {
      await disk.write("BOK!",9*512);
      if (fault==="large") await disk.truncate(2**40);
      if (fault==="partition") await disk.write(Buffer.of(0xef),0,1,450);
      if (fault==="marker") await disk.write("MNR2",10*512);
      if (fault==="selector") await disk.write("XOK!",8*512);
      if (fault==="both slots") {
        const payload = (await readFile(images+"/test-2.olst")).subarray(256);
        await disk.write(payload,0,payload.length,97*1048576);
        for (const start of [49,97]) await disk.write("bad",start*1048576+512);
      }
    } finally { await disk.close(); }
    const before = await region(image,0,11*512);
    const router = boot(t,dir,"router",[["wan","01:01"],["lan","02:01"]]);
    if (fault==="both slots") {
      await router.expect(/failed slot B/);
      await router.expect(/failed slot A/);
      before.fill(0,9*512,10*512);
    }
    await router.expect(/automatic Rescue/);
    await router.expect(/booting embedded Rescue EFI/);
    await router.expect(/lwIP listening/);
    assert.deepEqual(await region(image,0,11*512),before);
  });
}

if (browserInstall) test("browser repair keeps identity and saved LAN after slot damage", async t => {
  const dir = await mkdtemp("/tmp/openlepus-repair-");
  t.after(() => rm(dir,{recursive:true,force:true}));
  const image = dir+"/state.img";
  execFileSync("cp",["--sparse=always",images+"/factory.img",image]);
  const disk = await open(image,"r+");
  await seedSettings(dir,disk);
  await disk.write(Buffer.alloc(512),0,512,49*1048576);
  await disk.close();
  const before = await deviceData(image);
  const checkData = await seedData(dir);
  const port = await loopbackPort();
  const router = boot(t,dir,"router",[["wan","01:01"],["lan","02:01"]],undefined,{rescuePort:port});
  await recover(t,router,port,image,true);
  await router.expect(/booti slot B trial=1/);
  await router.expect(/persistent data mounted/);
  await router.expect(/routing ready/);
  assert.equal(await deviceData(image),before);
  const client = boot(t,dir,"client",[["lan","02:02"]],0);
  await client.expect(/gateway=10\.42\.7\.1 /);
  await router.stop();
  await checkData();
});

if (direct && process.env.OPENLEPUS_RECOVERY) test("U-Boot preserves an unmountable data partition", async t => {
  const dir = await mkdtemp("/tmp/openlepus-data-");
  t.after(() => rm(dir,{recursive:true,force:true}));
  const image = dir+"/state.img";
  execFileSync("cp",["--sparse=always",images+"/factory.img",image]);
  const disk = await open(image,"r+");
  try {
    // Invalidate the primary ext4 superblock without touching vda2 or slots.
    await disk.write(Buffer.alloc(1024),0,1024,1048576+1024);
  } finally { await disk.close(); }
  const digest = async () => createHash("sha256")
    .update(await region(image,1048576,16*1048576)).digest("hex");
  const before = await digest();
  const router = boot(t,dir,"router",[["wan","01:01"],["lan","02:01"]]);
  await router.expect(/persistent data unavailable/);
  await router.expect(/routing ready/);
  await router.stop();
  assert.equal(await digest(),before);
});
