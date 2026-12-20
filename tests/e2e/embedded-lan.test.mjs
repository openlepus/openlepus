import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";
import { auditBusybox } from "./image-busybox-audit.mjs";
import { client, openDhcp } from "./dhcp-client.mjs";
import { upstreamDhcp } from "./dhcp-upstream.mjs";
import { leaseLookups } from "./dns-wire.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot, networkOnReload, wiredServices } from "./router-lab.mjs";
import { serviceLan } from "./service-client.mjs";
import { checkDeviceIdentity } from "./setup-card.mjs";

test("the standalone wired device serves DHCP, local names and HTTPS", {timeout:120000}, async t => {
  const image = buildPath("device/boot.cpio");
  assert.equal((await stat(image)).mode & 0o777, 0o600);
  const input = await readFile(image);
  const files = execFileSync("cpio", ["-it", "--quiet"], {input, encoding:"utf8"}).trim().split("\n");
  assert.equal(new Set(files).size, files.length, "duplicate path in device image");
  assert.deepEqual(auditBusybox(input), [], "standalone device BusyBox inventory");
  const links = ["sbin/lepus", "sbin/network", "sbin/manager", "sbin/httpd", "sbin/dhcpd", "sbin/dnsd", "sbin/ntpd"];
  for (const path of ["init", ...links]) {
    assert(files.includes(path), path);
  }
  assert(files.includes("sbin/init"));
  const extracted = await mkdtemp("/tmp/openlepus-wired-init-");
  t.after(() => rm(extracted, {recursive:true, force:true}));
  execFileSync("cpio", ["-id", "--quiet", "init", "sbin/init", ...links], {cwd:extracted, input});
  const [bootEntry, initEntry] = await Promise.all([stat(extracted + "/init"), stat(extracted + "/sbin/init")]);
  assert.equal(bootEntry.dev, initEntry.dev);
  assert.equal(bootEntry.ino, initEntry.ino);
  const executable = await stat(extracted + "/sbin/lepus");
  for (const link of links) {
    const entry = await stat(extracted + "/" + link);
    assert.equal(entry.dev, executable.dev, link);
    assert.equal(entry.ino, executable.ino, link);
  }
  assert(!files.some(path => path === "router" || path === "network" || path.startsWith("usr/sbin/lepus-")));
  assert(!files.some(path => /(^|\/)(dnsmasq|lab|observer|hostapd|nginx|admin\.conf|https-trace)$/.test(path)));
  const card = checkDeviceIdentity("device", input);

  // A socket-only link gives QEMU no opportunity to answer for the guest.
  const {path, scope, device, dir, wired} = await serviceLan(t, false, undefined, {embedded:true});
  const link = await openDhcp(t, path, scope);
  const peer = client(10);
  const {address} = await link.bind(peer, {hostname:"Desk"});
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);
  await link.quiet();
  await device.stop();

  // Reattach the same state disk on an isolated loopback-only HTTPS link.
  const port = await loopbackPort();
  const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port,
    {wired, reuseState:true, startup:true});
  await router.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  http:\/\/127\.0\.0\.1:8787\/$/]);
  const page = await admin(t, port, {services:wiredServices, router, identity:"device", card});
  const network = await networkOnReload(page);
  assert.equal(network.controller, "Current");
  assert.equal(network.leases.length, 1);
  assert.equal(network.leases[0].address, address.join("."));
  assert.equal(network.leases[0].name, "Desk");

  // The selected WAN server disappears after its offer. Confirm locally
  // and read back the LAN lease while the first transaction is unanswered.
  const upstream = await upstreamDhcp(t, dir + "/wan", {silentFirst:true, echo:true});
  if (!await page.locator("#set-dhcp").isVisible()) await page.locator("#wired-toggle").click();
  await page.locator("#set-dhcp").check();
  await page.locator("#apply:enabled").click();
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").click();
  await router.expect(/^settings committed$/);
  const waiting = await networkOnReload(page);
  assert.equal(waiting.controller, "Current");
  assert.equal(waiting.uplink.state, "Waiting");
  assert.equal(waiting.leases[0].address, address.join("."));
  assert.equal(upstream.acks, 0);
  await page.locator("#wan-ip").filter({hasText:"192.0.2.40/24"}).waitFor({timeout:80000});
  assert(upstream.unanswered >= 2 && upstream.unanswered <= 4);
  assert.notEqual(upstream.firstXid, upstream.replacementXid);
  assert(upstream.acks > 0);
  await page.locator("#wan-link[data-state=up]").waitFor();
  assert(upstream.gatewayEchoes > 0);
  const bound = await networkOnReload(page);
  assert.equal(bound.uplink.state, "Bound");
  assert.equal(bound.leases[0].address, address.join("."));
});
