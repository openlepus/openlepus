import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import test from "node:test";
import { loopbackPort } from "./loopback.mjs";
import { readOnlyWired } from "./wired-settings.mjs";
import {
  admin, boot, connectLab, firmware, localizedError, networkOnReload, radioServices,
  resumeManagement, secondAdmin, subscriptionOnReload, wiredServices,
} from "./router-lab.mjs";
import { interruptedTrials, serviceReadiness } from "./controller.mjs";
import { wanLease } from "./uplink.mjs";
import { serviceClient } from "./service-client.mjs";
import { buildPath } from "./artifacts.mjs";
import { checkDeviceIdentity } from "./setup-card.mjs";

assert(!firmware, "Use firmware.test.mjs for installed EFI images");

test("WAN DHCP renewal, expiry and upstream DNS recovery", wanLease);

for (const type of [1, 255]) {
  test("wired device answers DHCP client type " + type + " and DNS on the same link",
    {timeout:45000}, t => serviceClient(t, type));
}

test("isolated IPv4 routing, authenticated subscriptions and recoverable settings", async t => {
  const dir = await mkdtemp("/tmp/openlepus-links-");
  try {
    const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {startup:true});
    const {upstream, client, page, translated} = await connectLab(t, dir, router);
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
    await settings(t, page, router, client, en);
    await page.locator("#wifi-name").filter({hasText:"客厅-Lab"}).waitFor();
    await page.locator("#wifi-clients").filter({hasText:"已关联"}).waitFor();
    await page.screenshot({path:buildPath("router.png"),fullPage:true});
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
    await offline.screenshot({path:buildPath("network.png"),fullPage:true});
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
    // The replacement must recover the confirmed AP even without an uplink.
    router.send("stop-owner");
    const [, pid] = await router.expect(/^init: stop-owner pid=(\d+)$/);
    await router.expect(new RegExp("^init: reaped pid=" + pid + " status=143$"));
    await router.expect(/^routing ready /);
    await router.expect(/^station DHCP ready$/);
    await page.locator("#wifi-clients").filter({hasText:"已关联"}).waitFor();
    const restored = await networkOnReload(offline);
    assert.equal(restored.controller, "Current");
    assert.equal(restored.wireless.ssid, "客厅-Lab");
    assert.equal(restored.wireless.enabled, true);
    assert.equal(restored.wireless.deadline, 0);
    assert.equal(restored.wireless.trial_id, undefined);
    assert.equal(restored.online, false);
    await localizedError(offline, "wireless/confirm", {deadline:radio.deadline, trial_id:radio.trial_id},
      409, "trial_expired", "en", "This trial has expired.");
    t.diagnostic("The network owner restored the confirmed AP while the upstream was down.");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("interrupted network trials recover a single owner and reject stale confirmations", interruptedTrials);

test("service readiness separates upstream loss, silent DNS and missing processes", serviceReadiness);

test("settings storage faults preserve confirmed records and live diagnosis", async t => {
  const dir = await mkdtemp("/tmp/openlepus-storage-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]]);
  const {page, client, translated} = await connectLab(t, dir, router);
  const en = await secondAdmin(page);
  async function inject(fault) {
    router.send("store-" + fault);
    await router.expect(new RegExp("^init: store-" + fault + "$"));
  }
  async function visible(kind, status, zh, english) {
    for (const [view, label] of [[page, zh], [en, english]]) {
      await view.locator("#storage[data-" + kind + "=" + status + "]")
        .filter({hasText:label}).waitFor({timeout:65000});
      assert.equal(await view.locator("#controller").getAttribute("data-state"), "current");
      assert.equal(await view.locator("#status").getAttribute("data-state"), "fresh");
      assert(await view.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    }
  }
  async function trial(last) {
    await page.locator("#set-last").fill(last);
    await page.locator("#apply").click();
    await router.expect(/^settings pending$/);
    await page.locator("#confirm:enabled").waitFor();
  }
  await page.locator("#wired-toggle").click();
  await inject("write");
  await trial("10.42.0.160");
  const pending = await networkOnReload(en);
  await page.locator("#confirm").click();
  await visible("wired", "write_failed", /保存失败/, /could not be saved/);
  const failed = await networkOnReload(en);
  assert.equal(failed.storage.wired, "write_failed");
  assert(failed.deadline > 0 && failed.deadline === pending.deadline);
  await localizedError(en, "wireless", {enabled:false,ssid:"test",password:""},
    503, "storage_unavailable", "en", "Settings storage unavailable. Try again later.");

  // The replacement reached the filesystem. Withhold only the directory flush.
  await inject("sync");
  await page.locator("#confirm").click();
  await visible("wired", "sync_pending", /尚未完成写入/, /have not finished saving/);
  assert(await page.locator("#confirm").isDisabled());
  assert(await en.locator("#wifi-apply").isDisabled());
  await localizedError(page, "config", failed.settings, 503,
    "storage_unavailable", "zh-CN", "设置存储暂不可用，请稍后重试。");
  // On reload the pending trial opens its editor and replaces the initial
  // selection. Measure the entire interval on that second, watched stream.
  const syncing = await sustainedControl(t, en, {history:true});
  assert.equal(syncing.deadline, pending.deadline);
  assert.equal(syncing.storage.wired, "sync_pending");
  await client.expect(translated);
  await inject("clear");
  await router.expect(/^settings committed$/);
  await page.locator("#apply:enabled").waitFor();
  const durable = await networkOnReload(en);
  assert.equal(durable.settings.last, "10.42.0.160");
  assert.equal(durable.deadline, 0);

  // Keep a non-default radio record on the same disk as the wired settings.
  await page.locator("#wifi-toggle").click();
  await page.locator("#wifi-ssid").fill("Storage-Lab");
  await page.locator("#wifi-password").fill(randomBytes(16).toString("hex"));
  await page.locator("#wifi-apply").click();
  await page.locator("#wifi-confirm:enabled").click();
  await page.locator("#wifi-result").filter({hasText:"无线设置已保存"}).waitFor();
  await inject("rename");
  await page.locator("#wifi-enabled").uncheck();
  await page.locator("#wifi-apply").click();
  await page.locator("#wifi-confirm:enabled").click();
  await visible("wireless", "write_failed", /保存失败/, /could not be saved/);
  await inject("restore");
  await visible("wireless", "restore_failed", /恢复失败/, /could not be restored/);
  assert(await page.locator("#apply").isDisabled());
  await inject("clear");
  await page.locator("#wifi-clients").filter({hasText:"已关联"}).waitFor();
  await page.locator("#apply:enabled").waitFor();

  // Reboot with an unacknowledged directory flush. Even if the candidate
  // landed on disk, the retained previous record is authoritative.
  await inject("sync");
  await trial("10.42.0.170");
  await page.locator("#confirm").click();
  await visible("wired", "sync_pending", /尚未完成写入/, /have not finished saving/);
  router.send("reboot");
  await router.expect(/init: ready pid=1/, 240000);
  await router.expect(/routing ready/);
  await router.expect(/station DHCP ready/);
  await page.locator("#wifi-clients").filter({hasText:"已关联"}).waitFor();
  await visible("wired", "restored", /已恢复/, /restored to the last confirmed/);
  const recovered = await networkOnReload(en);
  assert.equal(recovered.deadline, 0);
  assert.deepEqual(recovered.settings, durable.settings);
  assert.equal(recovered.wireless.ssid, "Storage-Lab");
  assert.equal(recovered.wireless.deadline, 0);
  await client.expect(translated);
});

test("wired device archive excludes peer programs, radio tools and test identities", async t => {
  async function archive(name) {
    const input = await readFile(buildPath(name + ".cpio"));
    const files = execFileSync("cpio", ["-it", "--quiet"], {input, encoding:"utf8"}).trim().split("\n");
    assert.equal(new Set(files).size, files.length, name + " duplicate path");
    t.diagnostic(name + " " + input.length + " bytes, " + files.length + " paths");
    return {input, files};
  }
  const lab = await archive("admin/router");
  const wired = await archive("wired/router");
  const candidate = await archive("dhcp");
  assert.deepEqual(candidate.files, ["usr/sbin/lepus-dhcpd"]);
  assert(!wired.files.includes(candidate.files[0]) && !lab.files.includes(candidate.files[0]));
  assert(candidate.input.includes(await readFile(buildPath("aarch64/lepus-dhcpd"))));
  const identity = await archive("wired/identity");
  assert.deepEqual(identity.files.sort(), ["etc/admin.crt", "etc/admin.key", "etc/admin.users"]);
  const peer = await readFile(buildPath("lab.cpio"));
  const labCard = checkDeviceIdentity("admin", lab.input, peer, wired.input, identity.input);
  const wiredCard = checkDeviceIdentity("wired", identity.input, peer, wired.input, lab.input);
  assert(labCard.password !== wiredCard.password && labCard.fingerprint !== wiredCard.fingerprint);
  const bootImage = await readFile(buildPath("wired/boot.cpio"));
  assert(bootImage.equals(Buffer.concat([wired.input, identity.input])));
  for (const name of ["init", "router", "bin/busybox", "usr/sbin/dnsmasq", "sbin/nft"]) {
    assert(wired.files.includes(name) && lab.files.includes(name), name);
  }
  for (const name of ["usr/sbin/nginx", "etc/admin.conf", "run/https-trace"]) {
    assert(!wired.files.includes(name) && !lab.files.includes(name), name);
  }
  assert(wired.files.includes("network") && !lab.files.includes("network"));
  for (const name of ["lab", "run/wifi/initial", "sbin/ip", "usr/sbin/iw", "usr/sbin/hostapd",
    "usr/bin/hostapd_cli", "sbin/wpa_supplicant", "sbin/wpa_cli", ...identity.files]) {
    assert(lab.files.includes(name) && !wired.files.includes(name), name);
  }
  // Check linked programs too. A renamed copy of the lab binary must fail.
  const labControls = ["OPENLEPUS_STATION", "/run/store-fault", "/run/owner-action", "/run/radio-fault",
    "OPENLEPUS_UPLINK", "/run/peer-action"];
  for (const [dev, fixture, markers] of [
    ["wired-fixture-init", "init", [...labControls, "init: commands status restart reboot poweroff"]],
    ["network", "lab", [...labControls, "OPENLEPUS_TRIAL", "OPENLEPUS_FORWARDING", "OPENLEPUS_LAN_BRIDGE",
      "dhcp-status", "stop-lan-dhcp", "stop-radio-dhcp", "owner: pids lan-dhcp=", "owner: lan-pss-kib ",
      "52:54:00:00:01:01", "origin.test", "transfer.example.com", "wlan1", "relay ready", "wpa_supplicant", "/run/wifi/ap.conf"]],
  ]) {
    const device = await readFile(buildPath("aarch64", dev));
    const development = await readFile(buildPath("aarch64", fixture));
    assert(wired.input.includes(device) && lab.input.includes(development));
    const contains = (binary, text) => binary.includes(text, "utf16le") || binary.includes(text);
    for (const marker of markers) {
      assert(contains(development, marker), "missing control marker " + marker);
      assert(!contains(device, marker), "unexpected fixture " + marker);
    }
  }
});

test("wired device retries a missing settings disk without using the root directory", async t => {
  const dir = await mkdtemp("/tmp/openlepus-no-state-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const wired = {wan:"eth1", lan:"eth0", stateDisk:"missing"};
  let starts = 0;
  const events = [];
  const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], undefined, {
    wired,
    onLine(line) {
      if (line === "startup owner") starts++;
      if (/^(startup settings|routing ready|settings committed)/.test(line)) events.push(line);
    },
  });
  const [, first] = await router.expect(/^init: owner pid=(\d+)$/);
  await router.expect(new RegExp("^init: reaped pid=" + first + " status=[1-9]\\d*$"));
  assert.equal(starts, 1);
  const [, next] = await router.expect(/^init: owner pid=(\d+)$/);
  assert.notEqual(next, first);
  assert.deepEqual(events, []);
});

test("wired device keeps management and rolls back a change on read-only storage", async t => {
  const dir = await mkdtemp("/tmp/openlepus-read-only-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const wired = await readOnlyWired(dir);
  const port = await loopbackPort();
  const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port, {wired, startup:true});
  await router.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  manager ready$/]);
  const page = await admin(t, port, {services:wiredServices, router, identity:"wired"});
  const en = await secondAdmin(page, "wired");
  const before = await networkOnReload(en);
  assert.equal(before.settings.last, "10.42.0.141");
  await page.locator("#wired-toggle").click();
  await page.locator("#set-last").fill("10.42.0.160");
  await page.locator("#apply").click();
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").click();
  for (const view of [page, en]) {
    await view.locator("#storage[data-wired=write_failed]").waitFor();
  }
  const pending = await networkOnReload(en);
  assert.equal(pending.settings.last, "10.42.0.160");
  assert(pending.deadline > 0);
  await router.expect(/^settings restored$/);
  const restored = await networkOnReload(en);
  assert.deepEqual(restored.settings, before.settings);
  assert.equal(restored.deadline, 0);
  assert.equal(restored.controller, "Current");
});

test("wired device serves both dashboards before its WAN connects", async t => {
  const dir = await mkdtemp("/tmp/openlepus-wired-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const port = await loopbackPort();
  const wired = {wan:"eth1", lan:"eth0"};
  const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port, {wired, startup:true});
  // With no client guest to boot, the first HTTPS request can arrive as
  // soon as the proxy starts. The manager binds independently of routing.
  await router.expect([
    /^routing ready wan=eth1 lan=eth0$/,
    /^trial windows wired=30$/,
    /^OpenLepus OS  manager ready$/,
  ]);
  const page = await admin(t, port, {services:wiredServices, router, identity:"wired"});
  const en = await secondAdmin(page, "wired");
  for (const view of [page, en]) {
    await view.locator("#setup[data-state=ready]").waitFor();
    await view.locator("#wifi-state[data-state=absent]").waitFor();
    assert(await view.locator("#wifi-toggle").isHidden());
    assert(await view.locator("#apply").isEnabled());
  }
  const network = await networkOnReload(en);
  assert.equal(network.controller, "Current");
  assert.equal(network.wireless, undefined);
  assert.equal(network.evidence.radio.state, "Absent");
  assert.equal(network.evidence.internet, "Unverified");
  assertFresh(network.evidence.sampled_at, network.evidence.radio.at);
  // A missing upstream must not prevent an ordinary local trial. The device
  // ignores lab serial commands and remains manageable through the LAN.
  router.send("poweroff");
  await page.locator("#wired-toggle").click();
  // This board has no radio subnet. Give its disconnected WAN an address
  // that the three-guest lab reserves for the simulated station network.
  await page.locator("#set-wan").fill("10.43.0.6");
  await page.locator("#set-wan-prefix").fill("29");
  await page.locator("#set-gateway").fill("10.43.0.5");
  await page.locator("#set-resolver").fill("10.43.0.4");
  await page.locator("#set-first").fill("10.42.0.117");
  await page.locator("#apply").click();
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").waitFor();
  await page.locator("#confirm").click();
  await router.expect(/^settings committed$/);
  await en.locator("#apply:enabled").waitFor({state:"attached"});
  const {data, feed} = await subscriptionOnReload(en);
  const saved = data["network.status"];
  assert.equal(saved.setup_lan, undefined);
  assert(await en.locator("#setup").isHidden());
  assert.deepEqual(saved.settings, {...network.settings, first:"10.42.0.117",
    wan:"10.43.0.6", wan_prefix:29, gateway:"10.43.0.5", resolver:"10.43.0.4"});
  assert.equal(saved.wan.address, "10.43.0.6/29");
  assert.equal(saved.lan.address, "10.42.0.1/24");
  assert.equal(saved.deadline, 0);
  assert.equal(saved.evidence.radio.state, "Absent");
  // Observe a new inventory sample even if the save took less than one poll.
  await feed.waitForFrame({
    timeout:10000,
    predicate({payload}) {
      const status = JSON.parse(payload).data?.["network.status"];
      const radio = status?.evidence.radio;
      return radio?.state === "Absent" && BigInt(radio.at) > BigInt(saved.evidence.radio.at);
    },
  });
  // Confirm DHCP offline, then exercise the device entry point with a
  // server on its socket-only WAN. This archive has no /lab executable.
  if (!await page.locator("#set-dhcp").isVisible()) await page.locator("#wired-toggle").click();
  await page.locator("#set-dhcp").check();
  await page.locator("#apply:enabled").click();
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").click();
  await router.expect(/^settings committed$/);
  const waiting = await networkOnReload(en);
  assert.deepEqual(waiting.settings, {...saved.settings, wan_mode:"Dhcp"});
  assert.deepEqual(waiting.uplink, {state:"Waiting"});
  const upstream = boot(t, dir, "upstream", [["wan","11:02"]], undefined, {uplink:true});
  await en.locator("#wan-ip").filter({hasText:"192.0.2.40/24"}).waitFor();
  await page.locator("#wan-resolver").filter({hasText:"203.0.113.53"}).waitFor();
  upstream.send("uplink-next");
  await upstream.expect(/^uplink ready 198\.51\.100\.1$/);
  const [nak] = await upstream.expect(/DHCPNAK\(eth0\) 192\.0\.2\.40 .*wrong network$/, 150000);
  t.diagnostic(nak);
  await en.locator("#wan-ip").filter({hasText:"198.51.100.60/25"}).waitFor({timeout:45000});
  await page.locator("#wan-resolver").filter({hasText:"203.0.113.54"}).waitFor();
  const rebound = await networkOnReload(en);
  assert.equal(rebound.uplink.gateway, "198.51.100.1");
  assert.deepEqual(rebound.settings, waiting.settings);
});

test("wired device leases to a single LAN peer with the port roles reversed", async t => {
  const dir = await mkdtemp("/tmp/openlepus-lease-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const wired = {wan:"eth0", lan:"eth1"};
  const router = boot(t, dir, "router", [["lan","21:01"],["wan","22:01"]], undefined, {wired});
  await router.expect(/^routing ready wan=eth0 lan=eth1$/);
  const client = boot(t, dir, "lease", [["lan","21:02"]]);
  await client.expect(/^lease=10\.42\.0\.1(?:[0-4]\d|50) mask=255\.255\.255\.0 gateway=10\.42\.0\.1 dns=10\.42\.0\.1$/);
});

// Exercise the same wired dependency graph on single- and dual-core guests.
for (const [radios, state, cpus] of [[0,"Absent",1], [1,"Unknown",2]]) {
  test("radio inventory with " + radios + " simulated radios preserves wired management", async t => {
    const dir = await mkdtemp("/tmp/openlepus-radio-");
    t.after(() => rm(dir, {recursive:true,force:true}));
    const router = boot(t,dir,"router",[["wan","01:01"],["lan","02:01"]],undefined,{radios,cpus});
    await router.expect(/routing ready/);
    const port = await loopbackPort();
    const client = boot(t,dir,"client",[["lan","02:02"]],port);
    await client.expect(/lease=10\.42\.0\..*gateway=10\.42\.0\.1/);
    await client.expect(/^relay ready$/);
    const page = await admin(t, port, {services:wiredServices});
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

function assertFresh(sampled, at) {
  const age = BigInt(sampled) - BigInt(at);
  assert(age >= 0n && age < 6n, "unexpected age " + age);
}

async function originOutage(t, page, en, upstream, client) {
  upstream.send("pause-origin");
  await upstream.expect(/^init: pause-origin pid=/);
  await client.expect(/^probe failed$/);
  // Require another ping started after the failed HTTP request. A cached
  // result from before the outage cannot satisfy this check.
  const {feed, data} = await subscriptionOnReload(en);
  const start = BigInt(data["network.status"].evidence.sampled_at);
  const {payload} = await feed.waitForFrame({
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

// Idle, slow association and blocked persistence must all preserve controller
// progress beyond the stale threshold, measured on the device clock.
async function sustainedControl(t, page, {apply, history} = {}) {
  const {feed, data} = await subscriptionOnReload(page, {history});
  const before = data["network.status"];
  assert.equal(before.controller, "Current");
  const syncing = before.storage?.wired === "sync_pending";
  let start, now = Number(data["system.uptime"]);
  let network = before;
  const observed = feed.waitForFrame({
    timeout:25000,
    predicate({payload}) {
      const frame = JSON.parse(payload);
      assert.notEqual(frame.type, "unavailable");
      network = frame.data?.["network.status"] ?? network;
      now = Number(frame.data?.["system.uptime"] ?? now);
      assert.equal(network.controller, "Current");
      assert.deepEqual(network.settings, before.settings);
      if (syncing) {
        assert.equal(network.storage.wired, "sync_pending");
        assert.equal(network.deadline, before.deadline);
      }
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
  assert.equal(await page.locator("#apply").isEnabled(), !syncing);
  const phase = syncing ? "during a storage fault" : apply ? "during radio activation" : "while idle";
  t.diagnostic("Controller current for " + (now-start) + " s " + phase);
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
  const {settings, leases} = await networkOnReload(en);
  const client = leases.find(lease => lease.name === "openlepus-client");
  assert(client);
  // Each candidate is sent directly to the service to test admission
  // independently of the validation in the Wasm client.
  const incomplete = {...settings};
  delete incomplete.wan_mode;
  await localizedError(page, "config", incomplete, 400, "settings_format", "zh-CN",
    "请检查设置字段及格式");
  await localizedError(en, "config", incomplete, 400, "settings_format", "en",
    "Check the settings fields and format.");
  for (const [changes, code, zh, english] of [
    [{wan_prefix:26, gateway:"192.0.2.65"}, "wan_gateway",
      "网关须为外网子网内的另一个可用地址", "Use a different host address in the WAN subnet for the gateway."],
    [{wan:"10.42.0.201", wan_prefix:28, gateway:"10.42.0.193"}, "network_overlap",
      "外网、局域网和无线子网不能重叠", "WAN, LAN and wireless subnets must not overlap."],
    [{wan:"10.43.0.6", wan_prefix:29, gateway:"10.43.0.5"}, "network_overlap",
      "外网、局域网和无线子网不能重叠", "WAN, LAN and wireless subnets must not overlap."],
    [{resolver:settings.lan}, "resolver_invalid",
      "请使用可通过外网访问的上游 DNS 地址", "Use an upstream DNS address reachable through the WAN."],
    [{lan:"10.42.0.254", first:settings.lan, last:settings.lan}, "pool_conflict",
      "地址池不能包含管理地址", "The DHCP pool cannot include the management address."],
    [{lan:client.address, first:"10.42.0.20", last:"10.42.0.29"}, "lease_conflict",
      "管理地址与已分配的租约冲突", "The management address conflicts with an active lease."],
  ]) {
    await localizedError(page, "config", {...settings, ...changes}, 422, code, "zh-CN", zh);
    await localizedError(en, "config", {...settings, ...changes}, 422, code, "en", english);
  }
  const invalid = {...settings, first:settings.lan, last:"10.42.0.8"};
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
  await en.screenshot({path:buildPath("wireless-en.png"),fullPage:true});
  await en.setViewportSize({width:1280,height:800});
  assert(await en.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await en.screenshot({path:buildPath("desktop-en.png"),fullPage:true});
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

async function settings(t, page, router, client, en) {
  const fill = (id, value) => page.locator("#set-" + id).fill(value);
  const apply = () => page.locator("#apply").click();
  const before = (await networkOnReload(en)).settings;
  const first = "10.42.0.1/24", second = "172.22.9.1/23";
  // The client and router share a /23 but belong to different /24s.
  // A hardcoded /24 in DHCP, the kernel or NAT would break this path.
  const candidate = {...before, wan:"192.0.2.3", wan_prefix:26,
    lan:"172.22.9.1", lan_prefix:23, first:"172.22.8.240", last:"172.22.8.249",
    resolver:"192.0.2.9"};
  const observed = value => page.waitForFunction(ip =>
    document.getElementById("lan-ip").textContent === ip &&
    document.getElementById("status").dataset.state === "fresh", value);
  await observed(first);
  await page.locator("#wired-toggle").click();
  async function change() {
    for (const field of ["wan","wan_prefix","lan","lan_prefix","first","last","resolver"]) {
      await fill(field.replace("_","-"), String(candidate[field]));
    }
    const response = page.waitForResponse(r => r.url().endsWith("/config"));
    await apply();
    const applied = await response;
    assert.equal(applied.status(), 202);
    assert.equal(applied.headers()["x-openlepus-code"],"switching");
    assert.deepEqual(JSON.parse(applied.headers()["x-openlepus-params"]), {address:candidate.lan, seconds:"30"});
    await router.expect(/settings pending/);
    const lease = await client.expect(/^lease=172\.22\.8\.24\d mask=255\.255\.254\.0 gateway=172\.22\.9\.1 dns=172\.22\.9\.1$/);
    t.diagnostic(lease[0]);
    await client.waitForRelay();
    await Promise.all([page, en].map(view =>
      resumeManagement(view, view.locator("#lan-ip").filter({hasText:second}))));
    await observed(second);
    assert.equal(await page.locator("#wan-ip").textContent(),"192.0.2.3/26");
  }
  await page.locator("#set-http").uncheck();
  await change();
  // Keep one observer on an old sample while the other reloads the live trial.
  const plot = page.locator("#traffic-plot");
  await page.locator("#traffic-pause:enabled").waitFor();
  await plot.press("Home");
  const held = await plot.getAttribute("aria-valuetext");
  assert.match(held, /下载.*上传/);
  await client.expect(/192\.0\.2\.1.*Connection refused/);
  await router.expect(/^station source=192\.0\.2\.3$/);
  const trial = await networkOnReload(en);
  assert.deepEqual(trial.settings, {...candidate, allow_http:false});
  assert(trial.deadline > 0 && trial.trial_id);
  await Promise.all([
    en.locator("#result").filter({hasText:"Trial"}).waitFor(),
    page.locator("#result").filter({hasText:"试用中"}).waitFor(),
  ]);
  // Wired checks pause while the trial owns those resources. Radio checks continue.
  assert.deepEqual(trial.health.map(s => s.service).sort(), radioServices);
  router.send("pause-owner");
  await router.expect(/^init: pause-owner pid=/);
  await readOnlyController(page, "zh-CN");
  await page.locator("#wired-review").waitFor();
  await rejectedChange(page, "confirm", trial.deadline, "zh-CN");
  const writes = [];
  const record = request => {
    if (request.method() === "POST" && request.url().includes("/api/v1/") &&
        !request.url().endsWith("/api/v1/events")) writes.push(request.url());
  };
  for (const view of [page, en]) view.on("request", record);
  const lost = page.locator("#status[data-state=stale]").waitFor();
  router.send("restart");
  await lost;
  await router.expect(/init: started pid=/);
  const again = await networkOnReload(en);
  assert.equal(again.controller, "Stale");
  assert.equal(again.deadline, trial.deadline);
  assert.equal(again.trial_id, trial.trial_id);
  await readOnlyController(en, "en");
  await en.locator("#wired-remaining").filter({hasText:/^0 s$/}).waitFor({timeout:45000});
  await page.locator("#wired-remaining").filter({hasText:/^0 秒$/}).waitFor();
  assert.equal(await page.locator("#traffic-pause").getAttribute("data-state"), "held");
  assert.equal(await plot.getAttribute("aria-valuetext"), held);
  assert(await page.locator("#confirm").isDisabled());
  assert(await en.locator("#confirm").isDisabled());
  // Changing locale reconnects to the same expired trial. Neither view
  // may replay a write or derive a fresh deadline from the new document.
  const switched = await subscriptionOnReload(en, {navigate:() => en.locator("#language").click()});
  const expired = switched.data["network.status"];
  assert.equal(expired.deadline, trial.deadline);
  assert.equal(expired.trial_id, trial.trial_id);
  assert.equal(expired.controller, "Stale");
  await en.locator('html[lang="zh-CN"] #wired-review[data-state="pending"]').waitFor();
  assert.equal(await en.locator("#wired-remaining").textContent(), "0 秒");
  assert(await en.locator("#confirm").isDisabled());
  router.send("resume-owner");
  await router.expect(/settings restored/);
  await client.expect(/^lease=10\.42\.0\.1(?:[0-4]\d|50) mask=255\.255\.255\.0 gateway=10\.42\.0\.1 dns=10\.42\.0\.1$/);
  await client.waitForRelay();
  await Promise.all([page, en].map(view =>
    resumeManagement(view, view.locator("#lan-ip").filter({hasText:first}))));
  await observed(first);
  for (const view of [page, en]) view.off("request", record);
  assert.deepEqual(writes, []);
  assert.deepEqual((await networkOnReload(en)).settings, before);
  await plot.press("Escape");
  await page.locator("#traffic-when").filter({hasText:"现在"}).waitFor();
  assert.notEqual(await plot.getAttribute("aria-valuetext"), held);
  await client.live(/^probe source=192\.0\.2\.2$/);
  if (!(await page.locator("#set-lan").isVisible())) await page.locator("#wired-toggle").click();
  // Keep navigation out of the live confirmation window. Verify the HTTP
  // acknowledgement, controller commit and rebooted configuration separately.
  await change();
  await client.expect(/^probe source=192\.0\.2\.3$/);
  const [result] = await Promise.all([
    page.waitForResponse(r => r.url().endsWith("/api/v1/confirm") && r.request().method() === "POST"),
    page.locator("#confirm").click(),
  ]);
  assert.equal(result.status(), 202);
  assert.equal(result.headers()["x-openlepus-code"], "saving");
  await router.expect(/settings committed/);
  await page.waitForFunction(() => document.getElementById("confirm").disabled);
  const disconnected = page.locator('#status[data-state="stale"]').waitFor();
  router.send("reboot");
  await disconnected;
  // QEMU 8.2 can spend over a minute unpacking the router initramfs on warm reset.
  await router.expect(/init: ready pid=1/, 240000);
  await router.expect(/routing ready/);
  await client.waitForRelay();
  await resumeManagement(page);
  router.mark("dashboard");
  await router.expect(/station DHCP ready/);
  await client.live(/^probe source=192\.0\.2\.3$/);
  const saved = await networkOnReload(page);
  assert.deepEqual(saved.settings, candidate);
  assert.equal(saved.deadline, 0);
  await observed(second);
  assert.equal(await page.locator("#set-first").inputValue(), candidate.first);
  assert.equal(await page.locator("#set-resolver").inputValue(), candidate.resolver);
  assert.equal(await page.locator("#wan-ip").textContent(),"192.0.2.3/26");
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
  await sustainedControl(t, en, {apply:() => apply.click()});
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
