import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { dnsCommand } from "./controller.mjs";
import { ACK, client, DISCOVER, openDhcp, REQUEST, shareLan } from "./dhcp-client.mjs";
import { leaseLookups } from "./dns-wire.mjs";
import { boot, connectLab, firmware, networkOnReload, servicesProfile } from "./router-lab.mjs";

const ip = address => Buffer.from(address.split(".").map(Number));
const mac = peer => peer.mac.toString("hex").match(/../g).join(":");
const reserved = client(50), mobile = client(51), fallback = client(52, 0), other = client(53, 0), spare = client(54);
const settings = {
  wan_mode:"Static", wan:"192.0.2.2", wan_prefix:24, gateway:"192.0.2.1", resolver:"192.0.2.1",
  lan:"10.42.0.1", lan_prefix:24, first:"10.42.0.100", last:"10.42.0.105", allow_http:true,
  reservations:[{mac:mac(reserved), address:"10.42.0.105"}],
};

async function setRadio(page, enabled) {
  await page.locator("#wifi-toggle").click();
  await page.locator("#wifi-enabled").setChecked(enabled);
  await page.locator("#wifi-apply").click();
  await page.locator("#wifi-confirm:enabled").click();
  await page.locator("#wifi-result").filter({hasText:"无线设置已保存"}).waitFor();
  const state = await networkOnReload(page);
  assert.equal(state.wireless.enabled, enabled);
  assert.equal(state.wireless.stations.length, enabled ? 1 : 0);
  return state;
}

function bindings(state) {
  return state.leases.map(({mac, address, name, expires}) => {
    assert(BigInt(expires) > BigInt(state.evidence.wired_dhcp_epoch));
    return {mac, address, name};
  });
}

async function restartRadioDhcp(router, before) {
  await dnsCommand(router, "stop-radio-dhcp");
  const until = performance.now() + 30000;
  while (performance.now() < until) {
    const after = await dnsCommand(router, "dhcp-status");
    assert.equal(after.lan, before.lan);
    if (after.radio !== before.radio && Number(after.radio) > 1) return after;
    await delay(150);
  }
  assert.fail("the radio worker did not recover");
}

for (const scope of ["shared", "separate"]) {
  test("Ethernet and simulated Wi-Fi leases on " + (scope === "shared" ? "a shared LAN" : "separate LANs"), {
    skip:!!firmware || servicesProfile !== "native", timeout:210000,
  }, async t => {
    const shared = scope === "shared";
    const dir = await mkdtemp("/tmp/openlepus-scope-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    await mkdir(dir + "/seed");
    await writeFile(dir + "/seed/settings", JSON.stringify(settings));
    const stations = [];
    const router = boot(t, dir, "router", [["wan","01:01"],["switch","02:01"]], undefined, {
      scope, onLine(line) {
        if (line.startsWith("station lease=")) stations.push(line);
      },
    });
    await router.expect(/^init: ready pid=1$/);
    const disconnect = await shareLan(t, dir, mobile.mac, fallback.mac, other.mac, reserved.mac, spare.mac);
    const {client:relay, page, translated} = await connectLab(t, dir, router);
    const initial = await networkOnReload(page);
    assert.deepEqual(initial.settings, settings);
    assert.equal(initial.wireless.stations.length, 1);
    const [station] = initial.wireless.stations;
    const wired = initial.leases.find(row => row.name === "openlepus-client");
    assert.equal(wired.mac, "52:54:00:00:02:02");
    const gateway = shared ? settings.lan : "10.43.0.1";
    assert.equal(stations.length, 1);
    const address = stations[0].split(" ")[1].slice("lease=".length);
    assert.deepEqual(stations, [
      "station lease=" + address + " mask=255.255.255.0 gateway=" + gateway + " dns=" + gateway,
    ]);
    assert.match(address, shared ? /^10\.42\.0\.10[0-4]$/ : /^10\.43\.0\.(?:[2-7]\d|80)$/);
    assert.notEqual(address, wired.address);
    assert.equal(initial.leases.length, shared ? 2 : 1);
    assert.equal(initial.leases.find(row => row.mac === station)?.address, shared ? address : undefined);
    assert.equal(initial.wireless_subnet?.address, shared ? undefined : gateway);
    router.send("owner-status");
    await router.expect(shared ? /^owner: lan-dhcp=1 radio-dhcp=0$/ : /^owner: lan-dhcp=1 radio-dhcp=1$/);
    let workers = await dnsCommand(router, "dhcp-status");
    assert(Number(workers.lan) > 1);
    assert.notEqual(workers.lan, workers.radio);
    if (shared) {
      assert.equal(workers.radio, "0");
      const disabled = await setRadio(page, false);
      assert.deepEqual(bindings(disabled), bindings(initial));
      assert.deepEqual(await dnsCommand(router, "dhcp-status"), workers);
      await relay.live(translated);
    } else {
      assert(Number(workers.radio) > 1);
    }

    // BusyBox supplies the Ethernet type followed by wlan1's MAC in option
    // 61. The Ethernet adapter has a different MAC. On the bridge the old
    // link is down before moving. Separate scopes can serve the ID at once.
    const id = Buffer.from("01" + station.replaceAll(":", ""), "hex");
    const moved = {...mobile, id};
    const server = ip(settings.lan);
    const link = await openDhcp(t, dir + "/peer", {
      mac:Buffer.from("525400000201", "hex"), server, router:server, dns:server,
      first:ip(settings.first), last:ip(settings.last), mask:ip("255.255.255.0"),
      leaseSeconds:3600, durable:true,
    });
    const plain = await link.bind(fallback, {hostname:"Reader"});
    const {expect, removed} = leaseLookups(link, fallback, plain.address);
    await expect("reader.lan.test", plain.address);
    // A detached station keeps its unexpired lease. A station on another
    // subnet must never contribute a name to this LAN.
    const name = "openlepus-station.lan.test";
    await expect(name, shared ? ip(address) : undefined);
    const {address:retained} = await link.bind(moved, {seconds:3600, hostname:"Moved"});
    assert.equal(retained.equals(ip(address)), shared);
    await expect("moved.lan.test", retained);
    await removed(name, shared ? ip(address) : undefined);
    const renewal = link.send(moved, REQUEST, {ciaddr:retained, unicast:true, hostname:"Moved"});
    assert.deepEqual(await link.reply(renewal, ACK), retained);
    const movedLease = (await networkOnReload(page)).leases.find(row => row.address === retained.join("."));
    assert.equal(movedLease.mac, mac(mobile));
    // A stable ID cannot transfer a commitment onto reserved hardware.
    link.send({...reserved, id}, DISCOVER, {flag:true});
    await link.quiet();
    const changed = await link.bind(mobile, {requested:retained});
    assert.deepEqual((await link.bind(fallback, {seconds:3600})).address, plain.address);
    const rival = await link.bind(other, {requested:ip(settings.last), seconds:10});
    assert.notDeepEqual(rival.address, ip(settings.last));
    link.send(spare, DISCOVER, {flag:true});
    await link.quiet();
    const fixed = await link.bind(reserved);
    assert.deepEqual(fixed.address, ip(settings.last));
    const all = [ip(wired.address), retained, changed.address, plain.address, rival.address, fixed.address];
    assert.equal(new Set(all.map(a => a.join("."))).size, 6);
    const full = await networkOnReload(page);
    assert.equal(full.dhcp.pool.available, 0);
    assert.equal(full.dhcp.pool.bound, 6);
    assert.deepEqual(bindings(full).map(row => row.address).sort(), all.map(a => a.join(".")).sort());
    // Only the short binding may become reusable. Wait for the
    // controller's capacity observation, including the DHCP guard second.
    link.forget(rival.address);
    await page.locator("#dhcp-pool").filter({hasText:"可用 1 / 6"}).waitFor({timeout:16000});
    assert.deepEqual((await link.bind(spare)).address, rival.address);
    disconnect();
    if (!shared) {
      workers = await restartRadioDhcp(router, workers);
      await setRadio(page, false);
    }
    const restored = await setRadio(page, true);
    assert.deepEqual(stations, [stations[0], stations[0]]);
    assert.equal(restored.leases.find(row => row.address === retained.join(".")).mac, shared ? station : mac(mobile));
    assert.equal(restored.dhcp.pool.bound, 6);
    assert.deepEqual(await dnsCommand(router, "dhcp-status"), workers);
    await relay.live(translated);
    t.diagnostic(scope + " LAN, wired " + wired.address + ", station " + address +
      ", same identifier via Ethernet " + retained.join(".") + ", changed identifier " + changed.address.join("."));
  });
}
