import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {copyFile, mkdtemp, open, readFile, rm, stat} from "node:fs/promises";
import {setTimeout as delay} from "node:timers/promises";
import test from "node:test";
import {gunzipSync} from "node:zlib";
import {slotTrace, traceSteps} from "./trace-steps.mjs";
import {region} from "./firmware-disk.mjs";
import {buildPath} from "./artifacts.mjs";
import {auditBusybox} from "./image-busybox-audit.mjs";
import {boot, connectLab, direct, firmware, firmwareName, images, slotHandoff} from "./router-lab.mjs";

assert(firmware, "Select OPENLEPUS_EFI and optionally OPENLEPUS_DIRECT_EFI");
const profile = process.env.OPENLEPUS_INSTALLED_DEVELOPMENT === "1" ? "development" : "maintenance";

test(firmwareName + ` installed ${profile} provisions a private login and enters lsh`, {timeout:120000}, async t => {
  const device = await region(images + "/factory.img", 65536, 65536);
  const slot = await readFile(images + "/factory.olst");
  const system = gunzipSync(slot.subarray(768 + Math.ceil(slot.readUInt32LE(260) / 512) * 512));
  assert.deepEqual(auditBusybox(system), [], "installed shell profile must not depend on BusyBox");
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
  router.send("status");
  await expect("Executable: /bin/lsh");
  await expect("lepus> ");
  await router.expect(/routing ready/);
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
  const update = await readFile(images + "/test-2.olst");
  const system = gunzipSync(update.subarray(768 + Math.ceil(update.readUInt32LE(260) / 512) * 512));
  assert.deepEqual(auditBusybox(system), [], "installed production profile must not depend on BusyBox");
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

test(firmwareName + ` signed updates disable and restore the ${profile} console`, {timeout:240000}, t => traceSteps(t, "firmware", async mark => {
  const dir = await mkdtemp("/tmp/openlepus-installed-transition-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  let serial = "";
  const trace = slotTrace(mark);
  const router = boot(t, dir, "router", [["wan", "01:01"], ["lan", "02:01"]], undefined, {
    onLine: trace.onLine,
    onSerialData: chunk => { serial += chunk.toString(); },
  });
  const {page, client} = await connectLab(t, dir, router, trace.observePage);
  const originalSeed = await region(dir + "/state.img", 65536, 65536);
  await page.locator("#update-toggle").click();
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
  assert.deepEqual(await region(dir + "/state.img", 65536, 65536), originalSeed);
  const before = serial.length;
  router.send("OPENLEPUS_UART_INPUT_SENTINEL");
  await delay(2000);
  assert(!/OPENLEPUS_UART_INPUT_SENTINEL|Press Enter to log in|login: |Password: |lepus> /.test(serial.slice(before)));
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
  assert.deepEqual(await region(dir + "/state.img", 65536, 65536), originalSeed);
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
