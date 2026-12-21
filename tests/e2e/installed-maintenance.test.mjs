import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {once} from "node:events";
import {copyFile, mkdtemp, open, readFile, rm, stat} from "node:fs/promises";
import {setTimeout as delay} from "node:timers/promises";
import {request} from "node:https";
import test from "node:test";
import {slotTrace, traceSteps} from "./trace-steps.mjs";
import {region} from "./firmware-disk.mjs";
import {buildPath} from "./artifacts.mjs";
import {checkInstalledCommands} from "./command-archive.mjs";
import {boot, connectLab, direct, firmware, firmwareName, images, slotHandoff} from "./router-lab.mjs";
import {ACK, REQUEST, client as dhcpClient, openDhcp, shareLan} from "./dhcp-client.mjs";
import {leaseLookups} from "./dns-wire.mjs";
import {setupCard} from "./setup-card.mjs";

assert(firmware, "Select OPENLEPUS_EFI and optionally OPENLEPUS_DIRECT_EFI");
const profile = process.env.OPENLEPUS_INSTALLED_DEVELOPMENT === "1" ? "development" : "maintenance";

test(firmwareName + ` installed ${profile} excludes restarts during a firmware update`,
  {timeout:150000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-installed-write-gate-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const serialPassword = (await readFile(images + "/admin/serial-password", "utf8")).trim();
  let serial = "", cursor = 0;
  const router = boot(t, dir, "router", [["wan", "01:01"], ["lan", "02:01"]], undefined, {
    onSerialData: chunk => { serial += chunk.toString(); },
  });
  async function prompt(text, timeout = 30000) {
    const until = Date.now() + timeout;
    while (Date.now() < until) {
      const index = serial.indexOf(text, cursor);
      if (index >= 0) { cursor = index + text.length; return; }
      await delay(25);
    }
    t.diagnostic(serial.slice(-4000).replaceAll(serialPassword, "<credential>"));
    throw Error("serial output not observed: " + text);
  }
  await prompt("Press Enter to log in", 30000);
  router.send("");
  await prompt("login: ");
  router.send("root");
  await prompt("Password: ");
  router.send(serialPassword);
  await prompt("lepus> ");
  const {page} = await connectLab(t, dir, router);
  await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
  const before = await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json());
  assert(before["lan-dnsd"] > 0);
  const review = role => page.evaluate(async role => {
    const response = await fetch("/api/v1/service/" + role);
    if (!response.ok) throw Error("missing " + role + " review");
    return response.json();
  }, role);
  const supervised = [await review("manager"), await review("network")];
  assert.deepEqual(supervised.map(intent => intent.target), ["manager","network"]);
  const bytes = await readFile(images + (direct ? "/test-3.olup" : "/test-3.olst"));
  const block = 131072;
  const prefix = 768 + 32 * Math.ceil((bytes.length - 768) / (block + 32));
  const origin = new URL(page.url()).origin;
  const {username, password} = setupCard(images + "/admin");
  const ca = await readFile(images + "/admin/server.crt");
  const upload = request(origin + "/api/v1/update", {
    method:"POST", auth:username + ":" + password, ca, agent:false,
    headers:{Origin:origin, "Content-Type":"application/octet-stream", "Content-Length":bytes.length},
  });
  upload.on("error", () => {});
  try {
    const received = once(upload, "response").then(([r]) => assert.fail("early status " + r.statusCode));
    if (direct) {
      upload.write(bytes.subarray(0, prefix + block + 8192));
      await Promise.race([received, router.expect(/update: first block durable/, 60000)]);
    } else {
      // Legacy OLST stages its whole upload before writing the inactive slot.
      // Holding a partial body tests the same lease during real staging.
      upload.write(bytes.subarray(0, 8192));
      await Promise.race([
        received,
        page.locator("#maintenance").filter({hasText:"设备正在接收镜像"}).waitFor({timeout:60000}),
      ]);
    }
    const web = await page.evaluate(async previous => {
      const response = await fetch("/api/v1/service/restart", {
        method:"POST", headers:{"Content-Type":"application/json"},
        body:JSON.stringify({owner:previous.owner, target:"lan-dnsd", epoch:previous["lan-dnsd"]}),
      });
      return response.status;
    }, before);
    assert.equal(web, 409);
    for (const intent of supervised) {
      const status = await page.evaluate(async intent => (await fetch("/api/v1/service/" + intent.target, {
        method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(intent),
      })).status, intent);
      assert.equal(status, 409);
      router.send("service restart " + intent.target);
      await prompt("Restart " + intent.target + ": unavailable");
      await prompt("lepus> ");
      const current = await review(intent.target);
      assert.equal(current.owner, intent.owner);
      assert.equal(current.epoch, intent.epoch);
    }
    router.send("service restart lan-dnsd");
    await prompt("Restart lan-dnsd: busy");
    await prompt("lepus> ");
    assert.deepEqual(await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json()), before);
  } finally { upload.destroy(); }
  await page.locator("#bundle:enabled").waitFor({state:"attached", timeout:60000});
  let after = 409;
  const releaseDeadline = performance.now() + 10000;
  while (after === 409 && performance.now() < releaseDeadline) {
    after = await page.evaluate(async previous => {
      const response = await fetch("/api/v1/service/restart", {
        method:"POST", headers:{"Content-Type":"application/json"},
        body:JSON.stringify({owner:previous.owner, target:"lan-dnsd", epoch:previous["lan-dnsd"]}),
      });
      return response.status;
    }, before);
    if (after === 409) await delay(100);
  }
  assert.equal(after, 202);
  assert(!serial.includes(serialPassword), "serial password must not be echoed");
});

test(firmwareName + ` installed ${profile} provisions a private login and enters lsh`, {timeout:120000}, async t => {
  const device = await region(images + "/factory.img", 65536, 65536);
  const {archive:system} = await checkInstalledCommands(images + "/factory", profile, direct);
  const entries = data => execFileSync("cpio", ["-it", "--quiet"], {input:data, encoding:"utf8"}).trim().split("\n");
  const seed = entries(device), signed = entries(system);
  for (const path of ["usr/bin/openssl", "usr/lib/libcrypto.so.3", "usr/lib/libssl.so.3"]) {
    assert.equal(signed.includes(path), !direct, path);
  }
  assert(seed.includes("etc/lepus-serial-credential"));
  for (const name of ["bin/lsh", "etc/securetty", "etc/lepus-native-shell"]) {
    assert(signed.includes(name), name);
    assert(!seed.includes(name), name);
  }
  assert(!signed.includes("etc/lepus-serial-credential"));
  for (const name of ["bin/busybox", "bin/sh", "lab", "router"]) assert(!signed.includes(name), name);
  const inspect = await mkdtemp("/tmp/openlepus-installed-links-");
  t.after(() => rm(inspect, {recursive:true, force:true}));
  const links = ["sbin/lepus", "bin/lsh", "bin/status", "sbin/network", "sbin/manager", "sbin/httpd", "sbin/dhcpd", "sbin/dnsd", "sbin/ntpd"];
  execFileSync("cpio", ["-id", "--quiet", ...links], {cwd:inspect, input:system});
  const shared = await stat(inspect + "/sbin/lepus");
  for (const link of links) {
    const entry = await stat(inspect + "/" + link);
    assert.equal(entry.ino, shared.ino, link);
    assert.equal(entry.dev, shared.dev, link);
  }
  assert.deepEqual(await readFile(inspect + "/sbin/lepus"), await readFile(buildPath(`aarch64/lepus-${profile}`)));
  const password = (await readFile(images + "/admin/serial-password", "utf8")).trim();
  const dir = await mkdtemp("/tmp/openlepus-installed-maintenance-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  let serial = "", cursor = 0;
  const router = boot(t, dir, "router", [["wan", "01:01"], ["lan", "02:01"]], undefined, {
    onSerialData: chunk => { serial += chunk.toString(); },
  });
  async function expect(text, timeout = 30000) {
    const until = Date.now() + timeout;
    while (Date.now() < until) {
      const index = serial.indexOf(text, cursor);
      if (index >= 0) { cursor = index + text.length; return; }
      await delay(25);
    }
    t.diagnostic(serial.slice(-8000).replaceAll(password, "<credential>"));
    throw Error("serial prompt not observed: " + text);
  }
  await expect("Press Enter to log in", 20000);
  router.send("");
  await expect("login: ");
  router.send("root");
  await expect("Password: ");
  router.send(password);
  await expect("lepus> ");
  router.send("version");
  await expect("OpenLepus factory");
  await expect("lepus> ");
  router.send("status");
  await expect("Executable: /bin/lsh");
  await expect("lepus> ");
  await router.expect(/routing ready/);
  router.send("status media");
  await expect("Installation media (read-only sample): " + (direct ? "recognized" : "unsupported"));
  await expect("lepus> ");
  for (const [command, marker] of [
    ["ls /proc", "meminfo"],
    ["cat /proc/meminfo", "MemTotal:"],
    ["tail /proc/1/net/route", "Iface"],
  ]) {
    router.send(command);
    await expect(marker);
    await expect("lepus> ");
  }
  let processOutput = "", processes = {};
  const processDeadline = Date.now() + 10000;
  do {
    const processStart = serial.length;
    router.send("ps");
    await expect("PID\tPPID\t");
    await expect("lepus> ");
    processOutput = serial.slice(processStart, cursor);
    processes = {};
    for (const [, pid, parent, role] of processOutput.matchAll(
      /^(\d+)\t(\d+)\t[^\r\n]*\t(network|manager|httpd|dhcpd|dnsd|ntpd)\r?$/gm,
    )) {
      assert(!processes[role], "duplicate " + role);
      processes[role] = {pid, parent};
    }
    if (Object.keys(processes).length === 6) break;
    await delay(150);
  } while (Date.now() < processDeadline);
  if (Object.keys(processes).length !== 6) t.diagnostic(JSON.stringify(processOutput));
  assert.deepEqual(Object.keys(processes).sort(), ["dhcpd", "dnsd", "httpd", "manager", "network", "ntpd"]);
  assert.equal(processes.network.parent, "1");
  assert.equal(processes.manager.parent, "1");
  for (const role of ["httpd", "dhcpd", "dnsd", "ntpd"]) {
    assert.equal(processes[role].parent, processes.network.pid, role);
  }
  assert.equal(new Set(Object.values(processes).map(p => p.pid)).size, 6);
  router.send("exit");
  await expect("Press Enter to log in");
  router.send("");
  await expect("login: ");
  assert(!serial.includes(password), "serial password must not be echoed");
});

test(firmwareName + ` installed ${profile} fails closed without its device credential`, {timeout:120000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-installed-no-credential-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  await copyFile(images + "/factory.img", dir + "/state.img");
  const seed = await region(dir + "/state.img", 65536, 65536);
  const name = Buffer.from("etc/lepus-serial-credential\0");
  const index = seed.indexOf(name);
  assert(index >= 0 && seed.indexOf(name, index + 1) < 0);
  // Keep the newc record size and all unrelated per-device data intact.
  seed[index + name.length - 2] = "x".charCodeAt(0);
  const disk = await open(dir + "/state.img", "r+");
  try { await disk.write(seed, 0, seed.length, 65536); }
  finally { await disk.close(); }
  let serial = "";
  const router = boot(t, dir, "router", [["wan", "01:01"], ["lan", "02:01"]], undefined, {
    onSerialData: chunk => { serial += chunk.toString(); },
  });
  await router.expect(/maintenance credential unavailable/);
  const {page} = await connectLab(t, dir, router);
  await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
  await delay(2000);
  assert(!/Press Enter to log in|login: |Password: |lepus> /.test(serial));
});

test(firmwareName + " production remains log-only with a retained serial credential", {timeout:120000}, async t => {
  const {slot:update, archive:system} = await checkInstalledCommands(images + "/test-2", "production", direct);
  const entries = execFileSync("cpio", ["-it", "--quiet"], {input:system, encoding:"utf8"}).trim().split("\n");
  for (const name of ["bin/lsh", "bin/busybox", "etc/securetty", "etc/lepus-native-shell", "etc/lepus-serial-credential"]) {
    assert(!entries.includes(name), name);
  }
  const dir = await mkdtemp("/tmp/openlepus-installed-production-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  await copyFile(images + "/factory.img", dir + "/state.img");
  const disk = await open(dir + "/state.img", "r+");
  try { await disk.write(update.subarray(256), 0, update.length - 256, 49 * 1048576); }
  finally { await disk.close(); }
  let serial = "";
  const router = boot(t, dir, "router", [["wan", "01:01"], ["lan", "02:01"]], undefined, {
    onSerialData: chunk => { serial += chunk.toString(); },
  });
  await router.expect(/routing ready/);
  const before = serial.length;
  router.send("OPENLEPUS_UART_INPUT_SENTINEL");
  await delay(2000);
  assert(!/OPENLEPUS_UART_INPUT_SENTINEL|Press Enter to log in|login: |Password: |lepus> /.test(serial.slice(before)));
});

// A progress event or a new boot slot cannot stand in for a delivered receipt.
async function installAndCheckReceipt(page, mark) {
  const start = await page.evaluate(() => performance.now());
  const [response] = await Promise.all([
    page.waitForResponse(r => r.request().method() === "POST" &&
      r.url().endsWith("/api/v1/update"), {timeout:120000}),
    page.locator("#install:enabled").click(),
  ]);
  assert.equal(response.status(), 202);
  assert.equal(response.headers()["x-openlepus-code"], "restarting");
  assert.equal(await response.finished(), null);
  // Large uploads can evict the response from Chrome's inspector cache.
  // Read the browser's completed same-origin transfer size instead.
  const bytes = await page.waitForFunction(({url, start}) =>
    performance.getEntriesByName(url, "resource")
      .find(entry => entry.initiatorType === "xmlhttprequest" && entry.startTime >= start)?.decodedBodySize,
    {url:response.url(), start}, {timeout:5000});
  const size = await bytes.jsonValue();
  assert(size > 0);
  const length = response.headers()["content-length"];
  if (length !== undefined) assert.equal(size, Number(length));
  mark("update-body", size);
}

// Compare the actual boot medium with the audited system, excluding the
// transport signature and unused space at the end of the 48 MiB slot.
async function checkSlot(disk, offsetMiB, release) {
  const signed = await readFile(images + "/" + release + ".olst");
  const payload = signed.subarray(256);
  assert(payload.length > 512 && payload.length <= 48 * 1048576);
  const installed = await region(disk, offsetMiB * 1048576, payload.length);
  assert(installed.equals(payload), release + " differs from the installed slot at " + offsetMiB + " MiB");
}

// Exercise the confirmed production slot through the Web UI while the
// optional console is absent. A separate peer owns the lease under test.
async function restartInstalledDhcp(t, dir, router, page, peer) {
  const server = Buffer.from([10,42,0,1]);
  const link = await openDhcp(t, dir + "/peer", {
    stopping:router.stopping, mac:Buffer.from("525400000201", "hex"),
    server, router:server, dns:server, mask:Buffer.from([255,255,255,0]),
    first:Buffer.from([10,42,0,100]), last:Buffer.from([10,42,0,150]),
    leaseSeconds:3600, durable:true, reference:false,
  });
  const {address} = await link.bind(peer, {hostname:"Desk"});
  const dns = leaseLookups(link, peer, address);
  await dns.expect("desk.lan.test", address);
  const snapshot = () => page.evaluate(async () => {
    const response = await fetch("/api/v1/service/restart", {cache:"no-store"});
    if (!response.ok) throw Error("cannot review installed workers");
    return response.json();
  });
  const before = await snapshot();
  assert(before["lan-dhcpd"] > 0 && before["lan-dnsd"] > 0);
  await page.locator("#diagnostics").evaluate(element => { element.open = true; });
  await page.locator("#service-restart-refresh").click();
  await page.locator("#service-restart-dhcp:enabled").click();
  await page.locator("#service-restart-confirm:enabled").click();
  await page.locator("#service-restart-feedback").filter({hasText:"服务已重启"}).waitFor();
  const after = await snapshot();
  assert.equal(after.owner, before.owner);
  assert.equal(after["lan-dnsd"], before["lan-dnsd"]);
  assert(after["lan-dhcpd"] > 0 && after["lan-dhcpd"] !== before["lan-dhcpd"]);
  await dns.expect("desk.lan.test", address);
  const renewal = link.send(peer, REQUEST, {ciaddr:address, unicast:true});
  assert.deepEqual(await link.reply(renewal, ACK), address);
  await dns.expect("desk.lan.test", address);
}

test(firmwareName + ` signed updates disable and restore the ${profile} console`, {timeout:240000}, t => traceSteps(t, "firmware", async mark => {
  const dir = await mkdtemp("/tmp/openlepus-installed-transition-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  let serial = "";
  const trace = slotTrace(mark);
  const router = boot(t, dir, "router", [["wan", "01:01"], ["switch", "02:01"]], undefined, {
    onLine: trace.onLine,
    onSerialData: chunk => { serial += chunk.toString(); },
  });
  await router.expect(/init: ready pid=1/);
  const peer = dhcpClient(10);
  const disconnect = await shareLan(router, dir, peer.mac);
  const {page, client} = await connectLab(t, dir, router, trace.observePage);
  const disk = dir + "/state.img";
  const originalSeed = await region(disk, 65536, 65536);
  await checkSlot(disk, 49, "factory");
  await page.locator("#update-toggle").click();
  await page.locator("#disk-sample").click();
  await page.locator("#disk-result").filter({
    hasText:direct ? "已识别系统布局，尚未验证镜像" : "不支持的磁盘布局",
  }).waitFor();
  assert.deepEqual(await region(dir + "/state.img", 65536, 65536), originalSeed);
  await page.locator("#bundle:enabled").setInputFiles(images + (direct ? "/test-2.olup" : "/test-2.olst"));
  await installAndCheckReceipt(page, mark);
  if (direct) await router.expect(slotHandoff("B", 1));
  else await router.expect(/OpenLepus EFI: selected slot B/);
  await router.expect(/routing ready/);
  await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
  await page.locator("#release").filter({hasText:"test-2 · B · 试用中"}).waitFor({timeout:60000});
  await client.waitForRelay();
  await page.locator("#accept:enabled").click();
  await page.locator("#release").filter({hasText:"test-2 · B · 已确认"}).waitFor({timeout:60000});
  await page.locator("#show-restart:enabled").click();
  const stale = page.locator('#status[data-state="stale"]').waitFor();
  await Promise.all([
    page.waitForRequest(r => r.url().endsWith("/api/v1/restart")).then(() => router.beginReboot()),
    page.locator("#do-restart").click(),
  ]);
  await stale;
  if (direct) await router.expect(slotHandoff("B", 0));
  else await router.expect(/OpenLepus EFI: selected slot B/);
  await router.expect(/routing ready/);
  await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
  await page.locator("#release").filter({hasText:"test-2 · B · 已确认"}).waitFor({timeout:60000});
  assert.deepEqual(await region(disk, 65536, 65536), originalSeed);
  await checkSlot(disk, 49, "factory");
  await checkSlot(disk, 97, "test-2");
  const before = serial.length;
  router.send("OPENLEPUS_UART_INPUT_SENTINEL");
  await delay(2000);
  assert(!/OPENLEPUS_UART_INPUT_SENTINEL|Press Enter to log in|login: |Password: |lepus> /.test(serial.slice(before)));
  await client.waitForRelay();
  await restartInstalledDhcp(t, dir, router, page, peer);
  disconnect();
  await client.live(/^probe source=192\.0\.2\.2$/);
  await checkInstalledCommands(images + "/test-3", profile, direct);
  await page.locator("#bundle:enabled").setInputFiles(images + (direct ? "/test-3.olup" : "/test-3.olst"));
  await installAndCheckReceipt(page, mark);
  if (direct) await router.expect(slotHandoff("A", 1));
  else await router.expect(/OpenLepus EFI: selected slot A/);
  await router.expect(/routing ready/);
  await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
  await page.locator("#release").filter({hasText:"test-3 · A · 试用中"}).waitFor({timeout:60000});
  await client.waitForRelay();
  await page.locator("#accept:enabled").click();
  await page.locator("#release").filter({hasText:"test-3 · A · 已确认"}).waitFor({timeout:60000});
  assert.deepEqual(await region(disk, 65536, 65536), originalSeed);
  await checkSlot(disk, 49, "test-3");
  await checkSlot(disk, 97, "test-2");
  let cursor = before;
  async function prompt(text) {
    const until = Date.now() + 30000;
    while (Date.now() < until) {
      const index = serial.indexOf(text, cursor);
      if (index >= 0) { cursor = index + text.length; return; }
      await delay(25);
    }
    throw Error("serial prompt not observed: " + text);
  }
  await prompt("Press Enter to log in");
  router.send("");
  await prompt("login: ");
  router.send("root");
  await prompt("Password: ");
  const password = (await readFile(images + "/admin/serial-password", "utf8")).trim();
  router.send(password);
  await prompt("lepus> ");
  assert(!serial.includes(password), "serial password must not be echoed");
}));
