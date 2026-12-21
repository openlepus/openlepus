import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { once } from "node:events";
import { constants, copyFile, stat, mkdtemp, open, readFile, rm } from "node:fs/promises";
import { request } from "node:https";
import { setTimeout as delay } from "node:timers/promises";
import test from "node:test";
import { gunzipSync } from "node:zlib";
import { deviceData, region, seedData, seedSettings, systemSlots } from "./firmware-disk.mjs";
import { auditBusybox } from "./image-busybox-audit.mjs";
import {checkInstalledCommands} from "./command-archive.mjs";
import { upstreamDhcp } from "./dhcp-upstream.mjs";
import { loopbackPort } from "./loopback.mjs";
import { recover, retryInstall, watchWrites } from "./recovery.mjs";
import {
  admin, boot, browserInstall, connectLab, direct, efiFirmware, firmware, firmwareName, images, localizedError, networkOnReload, secondAdmin, rescueBanner, slotHandoff, wiredServices,
} from "./router-lab.mjs";
import { checkDeviceIdentity, setupCard } from "./setup-card.mjs";
import { slotTrace, traceSteps } from "./trace-steps.mjs";

assert(firmware, "Set OPENLEPUS_EFI to external ARM64 UEFI firmware");

if (process.env.OPENLEPUS_LAB_REFERENCE !== "1" && !process.env.OPENLEPUS_INSTALLED_UPGRADE) {
  test(firmwareName + " installed virtual board identifies ports with a third NIC", async t => {
    const dir = await mkdtemp("/tmp/openlepus-installed-ports-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    // The extra fixture is enumerated first by this guest, pushing at least
    // one selected MAC to eth2. It is not attached to the LAN or WAN peer.
    let route;
    const router = boot(t, dir, "router", [["wan", "01:01"], ["lan", "02:01"], ["spare", "03:01"]], undefined, {
      onLine: line => { route ||= line.match(/^routing ready wan=(eth[0-2]) lan=(eth[0-2])$/); },
    });
    const {upstream, page} = await connectLab(t, dir, router);
    assert(route, "missing selected interface evidence");
    assert(route[1] === "eth2" || route[2] === "eth2", route[0]);
    assert.notEqual(route[1], route[2]);
    await upstream.stop();
    await page.locator("#wired-toggle").click();
    await page.locator("#set-dhcp").check();
    await page.locator("#apply:enabled").click();
    await router.expect(/^settings pending$/);
    await page.locator("#confirm:enabled").click();
    await router.expect(/^settings committed$/);
    const peer = await upstreamDhcp(t, dir + "/wan", {echo:true});
    await page.locator("#wan-ip").filter({hasText:"192.0.2.40/24"}).waitFor({timeout:45000});
    for (let i = 0; i < 900 && (peer.acks < 2 || peer.gatewayEchoes < 1); i++) await delay(50);
    assert(peer.acks >= 2, "WAN lease must be acquired and renewed");
    assert(peer.gatewayEchoes > 0, "gateway probe must reach the independent peer");
    await page.locator("#update-toggle").click();
    await page.locator("#show-restart:enabled").click();
    const stale = page.locator('#status[data-state="stale"]').waitFor();
    await page.locator("#do-restart").click();
    await stale;
    await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
    await page.locator("#wan-ip").filter({hasText:"192.0.2.40/24"}).waitFor({timeout:45000});
  });

  test(firmwareName + " installed system archive uses named hard links", async t => {
    const {archive} = await checkInstalledCommands(images + "/factory", "production", direct);
    const entries = execFileSync("cpio", ["-it", "--quiet"], {input:archive, encoding:"utf8"}).split("\n");
    for (const path of ["bin/busybox", "bin/lsh", "bin/sh", "lab", "router", "network"]) {
      assert(!entries.includes(path), path);
    }
    for (const path of ["usr/bin/openssl", "usr/lib/libcrypto.so.3", "usr/lib/libssl.so.3"]) {
      assert.equal(entries.includes(path), !direct, path);
    }
    const links = ["sbin/lepus", "sbin/network", "sbin/manager", "sbin/httpd", "sbin/dhcpd", "sbin/dnsd", "sbin/ntpd"];
    const dir = await mkdtemp("/tmp/openlepus-installed-archive-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    execFileSync("cpio", ["-id", "--quiet", "init", "sbin/init", ...links], {cwd:dir, input:archive});
    const init = await stat(dir + "/init"), initEntry = await stat(dir + "/sbin/init");
    assert.equal(init.ino, initEntry.ino);
    assert.equal(init.dev, initEntry.dev);
    const shared = await stat(dir + "/sbin/lepus");
    assert.notEqual(shared.ino, init.ino);
    for (const link of links) {
      const entry = await stat(dir + "/" + link);
      assert.equal(entry.ino, shared.ino, link);
      assert.equal(entry.dev, shared.dev, link);
    }
  });

  if (process.env.OPENLEPUS_UPDATE === "1") {
    test(firmwareName + " signed update has no BusyBox dependency", async () => {
      await checkInstalledCommands(images + "/test-2", "production", direct);
    });
  }

  test(firmwareName + " installed production UART remains log-only", async t => {
    const dir = await mkdtemp("/tmp/openlepus-installed-uart-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    const lines = [];
    const router = boot(t, dir, "router", [["wan", "01:01"], ["lan", "02:01"]], undefined, {
      onLine: line => lines.push(line),
    });
    await router.expect(/routing ready/);
    const start = lines.length;
    router.send("OPENLEPUS_UART_INPUT_SENTINEL");
    router.send("root");
    router.send("status");
    await delay(3000);
    assert(!lines.slice(start).some(line => /OPENLEPUS_UART_INPUT_SENTINEL|login: |Password: |lepus> |(?:^|\n)(?:\/|~) # /.test(line)));
  });
}

if (process.env.OPENLEPUS_LAB_REFERENCE === "1") {
  test("lab reference remains isolated from device images", async () => {
    assert(images.endsWith(direct ? "/direct-lab-reference" : "/efi-lab-reference"));
    assert.match(setupCard(images + "/admin").device, /LAB-REFERENCE/);
    const slot = await readFile(images + "/factory.olst");
    const archive = gunzipSync(slot.subarray(768 + Math.ceil(slot.readUInt32LE(260)/512)*512));
    assert(auditBusybox(archive).length > 0, "reference fixture must remain explicitly identified");
  });
}

test("the factory disk has its own login outside the portable system slot", async () => {
  const device = await region(images+"/factory.img",65536,65536);
  const slot = await readFile(images+"/factory.olst");
  const archive = gunzipSync(slot.subarray(768 + Math.ceil(slot.readUInt32LE(260)/512)*512));
  for (const file of ["usr/sbin/nginx", "etc/admin.conf"]) {
    assert(!archive.includes(file + "\0"), file);
  }
  const card = checkDeviceIdentity(images+"/admin", device, archive);
  const id = await readFile(images+"/admin/device-id");
  assert(device.includes(id) && card.device.endsWith(id.toString().trim()));
  const lab = setupCard("admin");
  assert(card.password !== lab.password && card.fingerprint !== lab.fingerprint);
  if (direct) assert(device.equals(await readFile(images+"/provision/device")));
});

async function blankDisk(dir) {
  const disk = await open(dir+"/state.img","wx");
  try {
    await disk.truncate(145*1048576);
  } finally {
    await disk.close();
  }
}

if (browserInstall) {
  const slotA = 49*1048576;
  for (const [write, sector] of [["first payload", slotA/512], ["receipt", 11]]) {
    test(`Web Rescue retries a failed ${write} write`, async t => {
      const dir = await mkdtemp("/tmp/openlepus-first-write-");
      t.after(() => rm(dir, {recursive:true, force:true}));
      await blankDisk(dir);
      const rescuePort = await loopbackPort();
      const router = boot(t, dir, "router", [], undefined, {rescuePort, failWriteSector:sector});
      await router.expect(/lwIP listening/);
      await retryInstall(rescuePort, dir+"/state.img", slotA, sector === slotA/512);
      await router.expect(slotHandoff("A", 0));
      await router.expect(/init: ready pid=1/);
    });
  }
}

test(firmwareName + " isolated IPv4 routing and authenticated subscriptions", t => traceSteps(t, "firmware", async mark => {
  const dir = await mkdtemp("/tmp/openlepus-links-");
  try {
    let checkData;
    const rescuePort = browserInstall ? await loopbackPort() : undefined;
    if (browserInstall) {
      await blankDisk(dir);
    } else if (direct) {
      execFileSync("cp",["--sparse=always",images+"/factory.img",dir+"/state.img"]);
      checkData = await seedData(dir);
    }
    const trace = slotTrace(mark);
    const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]],undefined,
      {rescuePort, startup:true, onLine:trace.onLine});
    if (browserInstall) await recover(t,router,rescuePort,dir+"/state.img");
    if (direct) {
      await router.expect(slotHandoff("A", 0));
      await router.expect(/init: ready pid=1/);
    } else if (efiFirmware) {
      await router.expect(/OpenLepus EFI: selected slot A/);
      await router.expect(/efi: EFI v[0-9]+[.][0-9]+/);
      await router.expect(/efi: .*INITRD=0x[0-9a-f]+/);
      await router.expect(/init: ready pid=1/);
    }
    const {page, client} = await connectLab(t, dir, router, trace.observePage);
    mark("dashboard");
    if (process.env.OPENLEPUS_UPDATE) await updateSystem(t, page, router, client, dir+"/state.img", {mark});
    if (checkData) {
      await router.stop();
      await checkData();
    }
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}));

// Hold the TLS request open until the guest has flushed the first block.
// A proxy or application staging the entire request would deadlock here.
async function interruptUpdate(page, en, router, image, upload, mark) {
  const bytes = await readFile(images+"/test-2.olup");
  const block = 131072;
  const prefix = 768 + 32 * Math.ceil((bytes.length - 768) / (block + 32));
  const origin = new URL(page.url()).origin;
  const {username,password} = setupCard(images+"/admin");
  const auth = username + ":" + password;
  const ca = await readFile(images+"/admin/server.crt");
  const records = await region(image,4096,1536);
  const base = 97*1048576;
  const untouched = await region(image,base+block,block);
  const nativeDevice = process.env.OPENLEPUS_LAB_REFERENCE !== "1";
  const serviceBefore = nativeDevice ? await page.evaluate(async () => {
    const response = await fetch("/api/v1/service/restart", {cache:"no-store"});
    if (!response.ok) throw Error("service snapshot unavailable");
    return response.json();
  }) : undefined;
  if (nativeDevice) assert(serviceBefore["lan-dnsd"] > 0);
  const serviceRestart = () => page.evaluate(async previous => {
    const response = await fetch("/api/v1/service/restart", {
      method:"POST", headers:{"Content-Type":"application/json"},
      body:JSON.stringify({owner:previous.owner, target:"lan-dnsd", epoch:previous["lan-dnsd"]}),
    });
    return response.status;
  }, serviceBefore);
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
    mark("corrupt-http", result.statusCode);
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
    mark("partial-send");
    const received = once(req,"response").then(([r])=>assert.fail("early status "+r.statusCode));
    req.write(bytes.subarray(0,prefix+block+8192));
    await Promise.race([received, router.expect(/update: first block durable/)]);
    mark("partial-durable");
    assert((await region(image,base,block)).equals(bytes.subarray(prefix,prefix+block)));
    await page.locator("#maintenance").filter({hasText:"正在写入系统镜像"}).waitFor();
    await en.locator("#maintenance").filter({hasText:"Writing system image"}).waitFor();
    assert(await page.locator("#bundle").isDisabled());
    await page.evaluate(() => window.finishPreview());
    await page.locator("#image-info").filter({hasText:"virt-a64 · test-2"}).waitFor({timeout:3000});
    // A late subscriber gets the current device state before the next block.
    const writing = await networkOnReload(en);
    await en.locator("#maintenance").filter({hasText:"Writing system image"}).waitFor();
    for (const view of [page, en]) {
      assert(await view.locator("#write-progress").isVisible());
      for (const id of ["apply","wifi-apply","install","bundle","show-reset","do-reset","show-restart","do-restart"]) {
        assert(await view.locator("#"+id).isDisabled(), id+" while writing");
      }
    }
    // Service admission is independent of disabled controls.
    await localizedError(en, "restart", {restart:writing.boot_session}, 409, "busy", "en", "Another operation is in progress.");
    if (nativeDevice) {
      assert.equal(await serviceRestart(), 409);
      const current = await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json());
      assert.deepEqual(current, serviceBefore);
    }
    assert.equal(await page.evaluate(async () => (await fetch("/api/v1/update", {
      method:"POST", headers:{"Content-Type":"application/octet-stream"},body:"bad",
    })).status),409);
  } finally {
    req.destroy();
    mark("partial-cut");
  }
  for (const view of [page, en]) {
    await view.locator("#install:enabled").waitFor({state:"attached"});
    assert.equal(await view.locator("#maintenance").textContent(), "");
    assert(await view.locator("#apply").isEnabled());
  }
  if (nativeDevice) {
    const deadline = performance.now() + 10000;
    let result = 409;
    while (result === 409 && performance.now() < deadline) {
      result = await serviceRestart();
      if (result === 409) await delay(100);
    }
    assert.equal(result, 202);
  }
  assert.equal(await upload(),422);
  bytes[prefix+block] ^= 1;
  await reject();
  assert((await region(image,base+block,block)).equals(untouched));
  assert((await region(image,4096,1536)).equals(records));
}

// OLST must be staged in full before it is verified and written. Keep a real
// upload incomplete while checking the shell-free production Web capability.
async function interruptLegacyUpdate(page, mark, repair) {
  const bytes = await readFile(images + "/test-2.olst");
  const before = await page.evaluate(async () => {
    const response = await fetch("/api/v1/service/restart", {cache:"no-store"});
    if (!response.ok) throw Error("service snapshot unavailable");
    return response.json();
  });
  assert(before["lan-dnsd"] > 0);
  const restart = () => page.evaluate(async previous => {
    const response = await fetch("/api/v1/service/restart", {
      method:"POST", headers:{"Content-Type":"application/json"},
      body:JSON.stringify({owner:previous.owner, target:"lan-dnsd", epoch:previous["lan-dnsd"]}),
    });
    return response.status;
  }, before);
  const origin = new URL(page.url()).origin;
  const {username, password} = setupCard(images + "/admin");
  const ca = await readFile(images + "/admin/server.crt");
  const upload = request(origin + "/api/v1/update", {
    method:"POST", auth:username + ":" + password, ca, agent:false,
    headers:{Origin:origin, "Content-Type":"application/octet-stream", "Content-Length":bytes.length},
  });
  upload.on("error", () => {});
  try {
    const early = once(upload, "response").then(([r]) => assert.fail("early status " + r.statusCode));
    upload.write(bytes.subarray(0, 8192));
    await Promise.race([
      early,
      page.locator("#maintenance").filter({hasText:"设备正在接收镜像"}).waitFor({timeout:60000}),
    ]);
    mark("legacy-partial-receive");
    assert.equal(await restart(), 409);
    const current = await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json());
    assert.deepEqual(current, before);
  } finally { upload.destroy(); }
  await page.locator("#bundle:enabled").waitFor({state:"attached", timeout:60000});
  if (repair) {
    // Slot R permits repair uploads but never admits service changes.
    // An aborted upload must leave the same owner and worker generations.
    assert.equal(await restart(), 409);
    const current = await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json());
    assert.deepEqual(current, before);
    return;
  }
  const deadline = performance.now() + 10000;
  let result = 409;
  while (result === 409 && performance.now() < deadline) {
    result = await restart();
    if (result === 409) await delay(100);
  }
  assert.equal(result, 202);
}

async function expectUpdatedSlot(router, trial) {
  if (direct) {
    await router.expect(slotHandoff("B", trial));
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

async function updateSystem(t, page, router, client, image, {mark, repair = false}) {
  mark(repair ? "repair" : "slot-trial");
  const version = value => page.waitForFunction(expected =>
    document.getElementById("release").textContent === expected, value, {timeout:60000});
  await version(repair ? "factory · R · 恢复模式" : "factory · A · 已确认");
  const en = await secondAdmin(page);
  await en.locator("#update-toggle").click();
  await en.locator("#release").filter({hasText: repair ? "Recovery" : "Confirmed"}).waitFor();
  // Check shared form errors once per update format. Keep the actual writes,
  // trial confirmation and reboot on installed and repaired images too.
  const checkForms = !repair && !browserInstall;
  if (checkForms) {
    await en.locator("#show-reset").click();
    await en.locator("#do-reset").click();
    await en.locator("#update-result").filter({hasText:"Enter RESET to confirm."}).waitFor();
    await localizedError(en, "reset", "reset", 422, "reset_token", "en", "Enter RESET to confirm.");
    await localizedError(page, "reset", "reset", 422, "reset_token", "zh-CN", "请输入 RESET 确认");
    await en.locator("#cancel-reset").click();
  }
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
  if (checkForms) {
    assert.equal(await upload(),422);
    assert.equal(await upload(en),422);
    assert.equal(await en.locator("#filename").textContent(), "bad.olst");
    small.write("virt-a64",12);
    assert.equal(await upload(),422);
  }
  if (direct && process.env.OPENLEPUS_INSTALLED_UPGRADE !== "1") {
    await interruptUpdate(page, en, router, image, upload, mark);
  }
  if (!direct && process.env.OPENLEPUS_INSTALLED_UPGRADE !== "1" &&
      process.env.OPENLEPUS_LAB_REFERENCE !== "1") {
    await interruptLegacyUpdate(page, mark, repair);
  }
  await en.close();
  const checkWrites = process.env.OPENLEPUS_INSTALLED_UPGRADE === "1" ?
    async () => {} : await watchWrites(page.locator("#maintenance"), mark);
  mark("install");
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
  mark("trial-routing");
  await version("test-2 · B · 试用中");
  mark("trial-ui");
  if (process.env.OPENLEPUS_INSTALLED_UPGRADE === "1") {
    // The older reference UI cannot render the new no-radio trial controls.
    // Load the new image's client before confirming the trial.
    await page.reload();
    await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
    await version("test-2 · B · 试用中");
  }
  // Finish any LAN lease handoff before issuing one-shot commands.
  await client.waitForRelay();
  mark("trial-relay");
  await page.locator('#status[data-state="fresh"]').waitFor();
  assert(await page.locator("#update-review").isVisible());
  for (const id of ["apply","wifi-apply","install","show-reset","show-restart"]) {
    assert(await page.locator("#"+id).isDisabled(), id+" during system trial");
  }
  mark("trial-config");
  const status = await page.evaluate(async () => (await fetch("/api/v1/config", {
    method:"POST",headers:{"Content-Type":"application/json"},body:"{}",
  })).status);
  mark("config-http", status);
  assert.equal(status,409);
  if (checkForms) {
    mark("confirm-abort");
    await page.route("**/api/v1/update/confirm", route => route.abort(), {times:1});
    await page.locator("#accept").click();
    await page.locator("#update-result").filter({hasText:"连接中断，请检查系统版本"}).waitFor();
    assert(await page.locator("#update-review").isVisible());
    assert(await page.locator("#show-restart").isDisabled());
  }
  mark("confirm-click");
  const [confirmation] = await Promise.all([
    page.waitForRequest(r => r.method() === "POST" && r.url().endsWith("/api/v1/update/confirm")),
    page.locator("#accept").click(),
  ]);
  mark("confirm-post");
  const response = await confirmation.response();
  if (response) mark("confirm-http", response.status());
  else mark("confirm-lost");
  assert.equal(response?.status(), 202, confirmation.failure()?.errorText);
  await version("test-2 · B · 已确认");
  mark("confirmed-ui");
  // The network can forward packets before the management service is up.
  // Establish a new, live subscription before checking a fresh page load.
  await page.locator("#show-restart:enabled").click();
  const stale = page.locator('#status[data-state="stale"]').waitFor();
  await Promise.all([
    page.waitForRequest(r => r.url().endsWith("/api/v1/restart")).then(() => {
      mark("restart-post");
      router.beginReboot();
    }),
    page.locator("#do-restart").click(),
  ]);
  await stale;
  mark("restart-stale");
  await expectUpdatedSlot(router, 0);
  mark("confirmed-routing");
  await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
  router.mark("dashboard");
  mark("restart-fresh");
  await page.locator("#restart-result[data-state=observed]").waitFor();
  await version("test-2 · B · 已确认");
  await client.waitForRelay();
  await page.locator('#status[data-state="fresh"]').waitFor();
  mark("reload");
  const reload = await page.reload();
  if (reload) mark("reload-http", reload.status());
  assert.equal(reload?.status(),200);
  await version("test-2 · B · 已确认");
}

const recoveryActions = direct ? ["reset","rescue"] : ["repair","reset","rescue"];
if (!browserInstall && process.env.OPENLEPUS_RECOVERY) for (const action of recoveryActions) {
  const names = {reset:"factory reset",rescue:"one-shot Rescue",repair:"repair"};
  test(firmwareName + " " + names[action], t => traceSteps(t, "firmware", async mark => {
    const dir = await mkdtemp("/tmp/openlepus-board-");
    t.after(() => rm(dir,{recursive:true,force:true}));
    const image = dir + "/state.img";
    const factory = images+"/factory.img";
    if (action === "rescue" && efiFirmware && !direct) {
      const source = await stat(factory);
      assert(source.isFile());
      assert.equal(source.size,193*1048576);
      assert.deepEqual(await region(factory,145*1048576,4),Buffer.from("OLST"));
    }
    // Request recovery only on a new offline copy in this test's private directory.
    await copyFile(factory,image,constants.COPYFILE_EXCL | constants.COPYFILE_FICLONE);
    const disk = await open(image,"r+");
    try {
      if (action==="repair") {
        for (const slot of [49,97]) await disk.write(Buffer.alloc(512),0,512,slot*1048576);
      }
      if (action==="reset") await seedSettings(dir,disk,true);
      if (action==="rescue") {
        assert.equal((await disk.write("ROK!",9*512)).bytesWritten,4);
        await disk.sync();
      }
    } finally { await disk.close(); }
    const before = await deviceData(image);
    const slots = action==="repair" ? null : await systemSlots(image);
    const checkData = direct ? await seedData(dir) : null;
    const trace = slotTrace(mark);
    const start = () => boot(t,dir,"router",[["wan","01:01"],["lan","02:01"]],undefined,{onLine:trace.onLine});
    const confirmed = direct ? slotHandoff("A", 0) : /selected slot A/;
    let router = start();
    if (action==="rescue") {
      if (direct) {
        await router.expect(rescueBanner);
        await router.expect(/lwIP listening/);
        await router.stop();
        router = start();
      } else {
        await router.expect(/selected slot R/);
        await router.expect(/routing ready/);
        if (process.env.OPENLEPUS_LAB_REFERENCE !== "1") {
          const upstream = boot(t,dir,"upstream",[["wan","01:02"]]);
          await upstream.expect(/upstream ready/);
          const port = await loopbackPort();
          const client = boot(t,dir,"client",[["lan","02:02"]],port);
          await client.expect(/relay ready/);
          const page = await admin(t,port,{services:wiredServices, router});
          await page.locator("#update-toggle").click();
          await page.locator("#show-restart:enabled").click();
          await page.locator("#do-restart").click();
        } else {
          router.send("reboot");
        }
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
    const page = await admin(t,port,{
      observePage:trace.observePage,
      ...(process.env.OPENLEPUS_LAB_REFERENCE !== "1" ? {services:wiredServices} : {}),
    });
    if (action==="repair") {
      await updateSystem(t, page, router, client, image, {mark, repair:true});
    } else {
      if (process.env.OPENLEPUS_LAB_REFERENCE === "1") {
        await page.locator("#wifi-name").filter({hasText:"Before-Reset"}).waitFor();
      }
      assert.equal(await page.locator("#set-last").inputValue(),"10.42.0.149");
      await page.locator("#update-toggle").click();
      await page.locator("#show-reset").click();
      await page.locator("#do-reset").click();
      await page.locator("#update-result").filter({hasText:"请输入 RESET"}).waitFor();
      await page.locator("#reset-text").fill("RESET");
      mark("reset-click");
      const stale = process.env.OPENLEPUS_LAB_REFERENCE !== "1" ?
        page.locator('#status[data-state="stale"]').waitFor() : null;
      await page.locator("#do-reset").click();
      await router.expect(confirmed);
      await router.expect(/factory reset complete/);
      mark("reset-complete");
      await router.expect(/routing ready/);
      if (stale) {
        await stale;
        await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
        await page.waitForFunction(() => document.getElementById("set-last").value === "10.42.0.150");
      }
      if (process.env.OPENLEPUS_LAB_REFERENCE === "1") {
        await page.locator("#wifi-name").filter({hasText:"OpenLepus-Lab"}).waitFor();
      }
      assert.equal(await page.locator("#set-last").inputValue(),"10.42.0.150");
      assert.equal(await page.locator("#release").textContent(),"factory · A · 已确认");
      assert.equal(await systemSlots(image),slots);
    }
    assert.equal(await deviceData(image),before);
    if (checkData) {
      await router.stop();
      await checkData();
    }
  }));
}

if (direct && !browserInstall) for (const fault of ["large","partition","marker","selector","both slots"]) {
  test(firmwareName + " Rescue after "+fault, async t => {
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
    await router.expect(rescueBanner);
    await router.expect(/lwIP listening/);
    assert.deepEqual(await region(image,0,11*512),before);
  });
}

if (browserInstall) test("browser repair keeps identity and saved LAN after slot damage", t => traceSteps(t, "firmware", async mark => {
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
  mark("repaired");
  await router.expect(slotHandoff("B", 1));
  mark("trial-b");
  await router.expect(/routing ready/);
  mark("trial-routing");
  await router.expect(/persistent data mounted/);
  assert.equal(await deviceData(image),before);
  const client = boot(t,dir,"client",[["lan","02:02"]],0);
  await client.expect(/gateway=10\.42\.7\.1 /);
  await router.stop();
  await checkData();
}));

if (direct && !browserInstall && process.env.OPENLEPUS_RECOVERY) test(firmwareName + " preserves an unmountable data partition", async t => {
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
  await router.expect(/routing ready/);
  await router.expect(/persistent data unavailable/);
  await router.stop();
  assert.equal(await digest(),before);
});
