import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";
import { tfBuild } from "./device-archive.mjs";
import { readNewc } from "./image-busybox-audit.mjs";
import { wiredIdentity } from "./bpi-r3-trace.mjs";
import { chromium } from "playwright-core";
import { bootR3, checkUpdateRefusal, guestCertificate } from "./bpi-r3.mjs";
import { loopbackPort } from "./loopback.mjs";
import { observeDashboard } from "./observations.mjs";
import { networkOnReload } from "./router-lab.mjs";
import { expectPost } from "./controller.mjs";
import { client, openDhcp, RELEASE } from "./dhcp-client.mjs";
import { leaseLookups } from "./dns-wire.mjs";
import { initialWired } from "./wired-settings.mjs";

async function dashboard(t, port, router, locale) {
  const cert = await guestCertificate(port, router.identity);
  const pin = createHash("sha256").update(cert.publicKey.export({type:"spki",format:"der"})).digest("base64");
  const browser = await chromium.launch({channel:"chrome", args:["--ignore-certificate-errors-spki-list="+pin]});
  t.after(() => browser.close());
  const page = await browser.newPage({locale,viewport:{width:390,height:844}});
  page.on("pageerror", e => t.diagnostic(e.message));
  await observeDashboard(page);
  await page.goto("https://127.0.0.1:"+port);
  return {page, cert};
}

async function post(page, path, body) {
  return page.evaluate(async ({path, body}) => {
    const result = await fetch("/api/v1/"+path, {
      method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(body),
    });
    return result.status;
  }, {path,body});
}

for (const locale of ["en-US","zh-CN"]) {
  test("TF restart and reset retain the wired identity in "+locale, {timeout:240000}, async t => {
    assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
    const dir = await mkdtemp("/tmp/openlepus-ops-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    const port = await loopbackPort();
    const router = await bootR3(t, dir, {port, allowReboot:true});
    const [, id, fingerprint] = router.identity;
    const {page, cert} = await dashboard(t, port, router, locale);
    const before = await networkOnReload(page);
    assert.equal(before.boot_session.length,36);
    assert.equal(before.slot ?? null, null);
    assert.equal(before.release ?? null, null);
    const label = tfBuild(readNewc(await readFile(buildPath("device-tf-local/boot.cpio"))));
    const title = (locale === "zh-CN" ? "构建版本 " : "Build ") + label;
    assert.equal(before.tf_build, label);
    await page.locator("#release").filter({hasText:title}).waitFor({state:"attached"});
    await checkUpdateRefusal(page);
    assert.equal(await post(page,"reset","RESET"),422);
    assert.equal(await page.locator("#install,#bundle").count(),0);
    const original = before.settings.last;
    const octets = original.split(".").map(Number);
    octets[3]--;
    const changed = octets.join(".");
    await page.locator("#wired-toggle").click();
    await page.locator("#set-last").fill(changed);
    await page.locator("#apply:enabled").click();
    await page.locator("#confirm:enabled").waitFor();
    assert.equal(await post(page,"restart",{restart:before.boot_session}),409);
    assert.equal(await post(page,"reset",{reset:"RESET",boot:before.boot_session}),409);
    await page.locator("#confirm:enabled").click();
    await page.locator("#apply:enabled").waitFor();
    const writes = [];
    page.on("request", r => {
      if (/\/api\/v1\/(restart|reset)$/.test(r.url())) writes.push(r.postDataJSON());
    });
    for (const action of ["restart","reset"]) {
      const net = await networkOnReload(page);
      await page.locator("#diagnostics summary").first().click();
      await page.locator("#release").filter({hasText:title}).waitFor();
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      await page.locator("#open-system").click();
      await page.locator("#show-"+action+":enabled").click();
      if (action==="reset") await page.locator("#reset-text").fill("RESET");
      const count = writes.length;
      await page.locator("#do-"+action).click();
      const [, nextId, nextPin] = await router.expect(wiredIdentity,90000);
      assert(nextId === id && nextPin === fingerprint, "wired identity changed");
      if (action==="reset") await router.expect(/factory reset complete/,90000);
      await router.expect(/routing ready wan=wan lan=lan0/,90000);
      await page.locator("#restart-result[data-state=observed]").waitFor({timeout:60000});
      const active = await guestCertificate(port, router.identity);
      assert(active.raw.equals(cert.raw), "wired TLS certificate changed");
      assert.equal(writes.length,count+1);
      const current = await networkOnReload(page);
      assert.notEqual(current.boot_session,net.boot_session);
      assert.equal(current.tf_build, label);
      await page.locator("#release").filter({hasText:title}).waitFor({state:"attached"});
      assert.equal(current.settings.last,action==="restart" ? changed : original);
      assert.equal(await post(page,"restart",{restart:net.boot_session}),409);
      assert.equal(await post(page,"reset",{reset:"RESET",boot:net.boot_session}),409);
      router.mark("verified "+action);
    }
  });
}

// Alternate the only LAN between a packet peer and a pinned browser. Each
// handoff cold boots the same card, so no process can carry state across it.
test("TF reservations protect released addresses and restore lease DNS", {timeout:240000}, async t => {
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
  const dir = await mkdtemp("/tmp/openlepus-reserved-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const ip = text => Buffer.from(text.split(".").map(Number));
  const macOf = peer => peer.mac.toString("hex").match(/../g).join(":");
  const server = ip(initialWired.lan);
  const owner = client(1,255), visitor = client(2), reader = client(3);
  const entry = {mac:macOf(owner), address:initialWired.last};
  const fixed = ip(entry.address);
  let identity;

  async function boot(port) {
    const router = await bootR3(t, dir, {port});
    const [, id, pin] = router.identity;
    if (identity) assert(identity.id === id && identity.pin === pin, "TF identity changed");
    identity = {id, pin};
    return router;
  }

  // The board generates a local MAC on first boot. Learn it once from the
  // first DHCP reply and require the same sender on subsequent boots.
  const mac = Buffer.alloc(6);
  const scope = {
    server, mac, mask:ip("255.255.255.0"), first:ip(initialWired.first), last:fixed,
    leaseSeconds:3600, router:server, dns:server, durable:true,
  };
  const first = await boot();
  const lan = await openDhcp(t, dir + "/lan", scope, frame => {
    if (mac[0] === 0 && frame[23] === 17 && frame.subarray(26,30).equals(server) &&
        frame.readUInt16BE(34) === 67) {
      assert.equal(frame[6] & 3, 2, "expected local unicast MAC");
      frame.copy(mac, 0, 6, 12);
    }
  });
  const occupied = (await lan.bind(visitor, {requested:scope.first, hostname:"Guest"})).address;
  assert.notDeepEqual(occupied, fixed);
  await leaseLookups(lan, visitor, occupied).expect("guest.lan.test", occupied);
  await lan.disconnect();
  await first.stop();

  const port = await loopbackPort();
  const second = await boot(port);
  const {page} = await dashboard(t, port, second, "zh-CN");
  const before = await networkOnReload(page);
  assert.equal(before.leases.length, 1);
  assert.equal(before.leases[0].address, occupied.join("."));
  await expectPost(page, "config", {...before.settings,
    reservations:[{...entry, address:occupied.join(".")}],
  }, 422, "reservation_conflict");
  const unchanged = await networkOnReload(page);
  assert.equal(unchanged.deadline, 0);
  assert.deepEqual(unchanged.settings, before.settings);

  await page.locator("#wired-toggle").click();
  await page.locator("#add-reservation").click();
  await page.locator("#reservation-mac-0").fill(entry.mac);
  await page.locator("#reservation-ip-0").fill(entry.address);
  await page.locator("#language").click();
  assert.equal(await page.locator("html").getAttribute("lang"), "en");
  assert.equal(await page.locator("#reservation-mac-0").inputValue(), entry.mac);
  assert.equal(await page.locator("#reservation-ip-0").inputValue(), entry.address);
  await page.locator("#apply:enabled").click();
  await page.locator("#confirm:enabled").waitFor();
  await page.locator("#language").click();
  assert.equal(await page.locator("html").getAttribute("lang"), "zh-CN");
  await page.locator("#confirm:enabled").click();
  await page.locator("#apply:enabled").waitFor();
  const saved = await networkOnReload(page);
  assert.equal(saved.deadline, 0);
  assert.deepEqual(saved.settings.reservations, [entry]);
  await page.close();
  await second.stop();

  const third = await boot();
  const link = await openDhcp(t, dir + "/lan", scope);
  const {address} = await link.bind(reader, {requested:fixed, hostname:"Reader"});
  assert.notDeepEqual(address, fixed);
  const dns = leaseLookups(link, reader, address);
  await dns.expect("guest.lan.test", occupied);
  async function claim() {
    assert.deepEqual((await link.bind(owner, {hostname:"Fixed"})).address, fixed);
    await dns.expect("fixed.lan.test", fixed);
  }
  await claim();
  link.send(owner, RELEASE, {ciaddr:fixed, selected:server, unicast:true});
  link.forget(fixed);
  await dns.removed("fixed.lan.test", fixed);
  assert.notDeepEqual((await link.bind(client(4), {requested:fixed})).address, fixed);
  await claim();
  await link.disconnect();
  await third.stop();

  const nextPort = await loopbackPort();
  const fourth = await boot(nextPort);
  const {page:view} = await dashboard(t, nextPort, fourth, "en-US");
  const current = await networkOnReload(view);
  assert.notEqual(current.boot_session, saved.boot_session);
  assert.equal(current.deadline, 0);
  assert.deepEqual(current.settings, saved.settings);
  assert.equal(current.dhcp.pool.bound, 4);
  const lease = current.leases.find(row => row.mac === entry.mac);
  assert.equal(lease?.address, entry.address);
  assert.equal(lease.name, "Fixed");
  for (const value of [lease.name, lease.mac, lease.address]) {
    await view.locator("#leases").filter({hasText:value}).waitFor();
  }
  await view.locator("#wired-toggle").click();
  assert.equal(await view.locator("#reservation-mac-0").inputValue(), entry.mac);
  assert.equal(await view.locator("#reservation-ip-0").inputValue(), entry.address);
});
