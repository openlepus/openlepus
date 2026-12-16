import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import test from "node:test";
import { clientLease } from "./controller.mjs";
import { ACK, DISCOVER, RELEASE, REQUEST, client, openDhcp } from "./dhcp-client.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot, firmware, networkOnReload, servicesProfile, wiredServices } from "./router-lab.mjs";

async function post(page, path, body, error) {
  const [status, code] = await page.evaluate(async ({path, body}) => {
    const response = await fetch("/api/v1/" + path, {
      method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(body),
      signal:AbortSignal.timeout(10000),
    });
    return [response.status, response.headers.get("X-OpenLepus-Code")];
  }, {path, body});
  assert.equal(status, error ? 422 : 202, path);
  if (error) assert.equal(code, error);
}

async function commit(page, router, candidate) {
  await post(page, "config", candidate);
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").waitFor();
  const trial = await networkOnReload(page);
  assert.deepEqual(trial.settings, candidate);
  const {deadline, trial_id} = trial;
  assert(deadline > 0);
  await post(page, "confirm", {deadline, trial_id});
  await router.expect(/^settings committed$/);
}

function mac(peer) {
  return peer.mac.toString("hex").match(/../g).join(":");
}

function ip(address) {
  return Buffer.from(address.split(".").map(Number));
}

function isolatedLan(t, dir, settings, hardware) {
  const server = ip(settings.lan);
  return openDhcp(t, dir + "/lan", {
    mac:Buffer.from(hardware, "hex"), server, router:server, dns:server,
    first:ip(settings.first), last:ip(settings.last), mask:ip("255.255.255.0"),
    leaseSeconds:3600, durable:true, reference:servicesProfile !== "dhcp",
  });
}

const scenario = servicesProfile === "dhcp"
  ? "wired reservations survive reboot and respect a lease granted during a trial"
  : "the " + servicesProfile + " profile rejects new wired reservations";
test(scenario, {
  skip:!!firmware, timeout:420000,
}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-reservation-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {radios:0});
  await router.expect(/routing ready/);
  const port = await loopbackPort();
  const relay = boot(t, dir, "client", [["lan","02:02"]], port);
  await relay.expect(/lease=10\.42\.0\..*gateway=10\.42\.0\.1/);
  await relay.expect(/^relay ready$/);
  const page = await admin(t, port, {services:wiredServices});
  const initial = await networkOnReload(page);
  const occupied = clientLease(initial);
  const owner = client(1,255), guest = client(2);
  const entry = {mac:mac(owner), address:initial.settings.last};
  assert.notEqual(occupied, entry.address);
  const candidate = {...initial.settings, reservations:[entry]};
  if (servicesProfile !== "dhcp") {
    await post(page, "config", candidate, "reservation_unavailable");
    return;
  }

  const pool = {offered:0, bound:1, declined:0, held:0, available:50, total:51};
  assert.deepEqual(initial.dhcp, {storage:"Ready", pool});
  for (const [reservations, error] of [
    [[{...entry, address:occupied}], "reservation_conflict"],
    [[{...entry, address:"10.42.0.99"}], "reservation_invalid"],
    [[entry, {...entry, address:"10.42.0.149"}], "reservation_duplicate"],
    [[entry, {...entry, mac:mac(guest)}], "reservation_duplicate"],
  ]) await post(page, "config", {...initial.settings, reservations}, error);
  const unchanged = await networkOnReload(page);
  assert.deepEqual(unchanged.settings, initial.settings);
  assert.equal(unchanged.deadline, 0);
  assert.equal(clientLease(unchanged), occupied);

  await commit(page, router, candidate);

  const disconnected = page.locator('#status[data-state="stale"]').waitFor();
  router.send("reboot");
  await disconnected;
  await router.expect(/init: ready pid=1/, 240000);
  await router.expect(/routing ready/);
  await page.locator('#status[data-state="fresh"]').waitFor({timeout:60000});
  const saved = await networkOnReload(page);
  assert.deepEqual(saved.settings, candidate);
  assert.equal(saved.deadline, 0);
  assert.equal(clientLease(saved), occupied);
  assert.deepEqual(saved.dhcp, {storage:"Ready", pool:{...pool, available:49}});

  // Remove the reservation temporarily. Hand the isolated LAN stream from
  // the HTTPS relay to independent DHCP clients before the trial expires.
  await post(page, "config", initial.settings);
  await router.expect(/^settings pending$/);
  await page.close();
  await relay.stop();
  const server = ip(initial.settings.lan), fixed = ip(entry.address);
  const link = await isolatedLan(t, dir, initial.settings, "525400000201");
  const borrowed = await link.bind(guest, {requested:fixed, seconds:120});
  assert.deepEqual(borrowed.address, fixed);
  await router.expect(/^settings restored$/, 65000);

  // Rollback protects the live trial lease. Renewing without option 51
  // must stay within its original 120 seconds instead of granting an hour.
  link.send(owner, DISCOVER, {flag:true});
  await link.quiet();
  const renewal = link.send(guest, REQUEST, {ciaddr:fixed, unicast:true});
  assert.deepEqual(await link.reply(renewal, ACK, borrowed.request), fixed);
  link.send(guest, RELEASE, {ciaddr:fixed, selected:server, unicast:true});
  link.forget(fixed);
  const dynamic = await link.bind(client(3), {requested:fixed});
  assert.notDeepEqual(dynamic.address, fixed);
  assert.deepEqual((await link.bind(owner)).address, fixed);
});

// A fallback boot after all leases have ended. Only the confirmed settings
// cross providers. No native worker archive or dnsmasq lease file is present.
async function fallback(t, port) {
  const dir = await mkdtemp("/tmp/openlepus-fallback-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const owner = client(1,255);
  const settings = {
    wan_mode:"Static", wan:"192.0.2.2", wan_prefix:24, gateway:"192.0.2.1", resolver:"192.0.2.1",
    lan:"10.42.0.1", lan_prefix:24, first:"10.42.0.100", last:"10.42.0.103", allow_http:true,
    reservations:[{mac:mac(owner), address:"10.42.0.103"}],
  };
  await mkdir(dir + "/seed");
  await writeFile(dir + "/seed/settings", JSON.stringify(settings));
  const wired = {wan:"eth1", lan:"eth0", seed:true};
  const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port, {wired});
  const ready = [/^routing ready wan=eth1 lan=eth0$/];
  if (port !== undefined) ready.push(/^OpenLepus OS  http:\/\/127\.0\.0\.1:8787\/$/);
  await router.expect(ready);
  return {dir, settings, owner, router};
}

const reference = {skip:!!firmware || servicesProfile === "dhcp", timeout:120000};
test(servicesProfile + " honors inherited wired reservations on a cold boot", reference, async t => {
  const {dir, owner, settings} = await fallback(t);
  const fixed = ip(settings.reservations[0].address);
  const link = await isolatedLan(t, dir, settings, "525400001201");
  const dynamic = await link.bind(client(2), {requested:fixed});
  assert.notDeepEqual(dynamic.address, fixed);
  assert.deepEqual((await link.bind(owner)).address, fixed);
});

test(servicesProfile + " allows keeping or removing an inherited reservation", reference, async t => {
  const port = await loopbackPort();
  const {router, settings} = await fallback(t, port);
  const page = await admin(t, port, {services:wiredServices, identity:"wired"});
  assert.deepEqual((await networkOnReload(page)).settings, settings);
  const [entry] = settings.reservations;
  for (const change of [{mac:mac(client(2))}, {address:"10.42.0.102"}]) {
    await post(page, "config", {...settings, reservations:[{...entry, ...change}]}, "reservation_unavailable");
  }
  const kept = {...settings, last:"10.42.0.104"};
  await commit(page, router, kept);
  assert.deepEqual((await networkOnReload(page)).settings, kept);
  const {reservations, ...cleared} = kept;
  await commit(page, router, cleared);
  const current = await networkOnReload(page);
  assert.deepEqual(current.settings, cleared);
  assert.equal(current.deadline, 0);
  await post(page, "config", kept, "reservation_unavailable");
});
