import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import test from "node:test";
import { ACK, NAK, REQUEST, client, openDhcp } from "./dhcp-client.mjs";
import { A, TXT, answer, query, rr } from "./dns-wire.mjs";
import { runFirmware } from "./rescue-guest.mjs";
import { boot, firmware, servicesProfile } from "./router-lab.mjs";

const ip = last => Buffer.from([10,42,0,last]);
const local = last => Buffer.from([10,0,2,last]);
const withDns = servicesProfile === "native";
const link = {mac:Buffer.from("525400000301", "hex"), mask:Buffer.from([255,255,255,0]), reference:false};
const linux = {
  ...link, server:ip(1), first:ip(100), last:ip(103), router:ip(1), dns:ip(1), leaseSeconds:3600, durable:true,
};
const rescue = {
  ...link, server:local(15), first:local(32), last:local(35), leaseSeconds:60, timeout:2000,
  dns:withDns ? local(15) : undefined,
};

// Query both owners' names on every boot, including the returning Linux
// instance. Verify source addresses, record contents, TTL and recursion.
async function checkOwner(lan, client, scope) {
  if (!withDns) return;
  const firmware = scope === rescue;
  const name = query("rescue.test");
  const marker = query("ready.openlepus.test", TXT);
  const flags = {aa:true, ra:!firmware};
  const missing = {...flags, code:3};
  assert.deepEqual(await lan.dns(client, scope.first, name),
    answer(name, firmware ? {...flags, record:rr(A, rescue.server, 0)} : missing));
  assert.deepEqual(await lan.dns(client, scope.first, marker),
    answer(marker, firmware ? missing : {...flags, record:rr(TXT, [5,...Buffer.from("wired")], 0)}));
}

test("Web Rescue keeps its volatile leases separate from the returning Linux owner", {timeout:120000}, async t => {
  assert(!firmware && (withDns || servicesProfile === "dhcp"));
  const dir = await mkdtemp("/tmp/openlepus-handoff-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const returning = client(1,255), rival = client(2), reserved = client(3);
  const stateImage = dir + "/state.img";
  const digest = async () => createHash("sha256").update(await readFile(stateImage)).digest("hex");
  const settings = {
    wan_mode:"Static", wan:"192.0.2.2", wan_prefix:24, gateway:"192.0.2.1", resolver:"192.0.2.1",
    lan:"10.42.0.1", lan_prefix:24, first:"10.42.0.100", last:"10.42.0.103", allow_http:true,
    reservations:[{mac:reserved.mac.toString("hex").match(/../g).join(":"), address:"10.42.0.103"}],
  };
  await mkdir(dir + "/seed");
  await writeFile(dir + "/seed/settings", JSON.stringify(settings));

  async function withLinux(reuseState, exercise) {
    const wired = {wan:"eth1", lan:"eth0", seed:!reuseState, reuseState};
    const router = boot(t, dir, "router", [["wan","11:01"],["lan","03:01"]], undefined, {wired});
    try {
      await router.expect(/^routing ready wan=eth1 lan=eth0$/);
      await exercise(await openDhcp(t, dir + "/lan", linux));
    } finally {
      await router.stop();
      for (const name of ["wan", "lan"]) await rm(dir + "/" + name, {force:true});
    }
  }

  // Keep an active dynamic binding and a reservation with no binding.
  // A restart must recover both from their respective durable records.
  await withLinux(false, async lan => {
    assert.deepEqual((await lan.bind(returning, {requested:ip(103)})).address, ip(100));
    await checkOwner(lan, returning, linux);
    t.diagnostic("Linux granted 10.42.0.100 and withheld the reserved 10.42.0.103");
  });
  await rm(dir + "/seed", {recursive:true});
  const before = await digest();
  await runFirmware(t, withDns ? "rescue-dhcp-dns" : "rescue-dhcp", {stateImage}, async peer => {
    const lan = await openDhcp(t, peer + "/lan", rescue);
    await lan.reply(lan.send(returning, REQUEST, {requested:ip(100), flag:true}), NAK);
    assert.deepEqual((await lan.bind(returning)).address, local(32));
    assert.deepEqual((await lan.bind(reserved)).address, local(33));
    await checkOwner(lan, returning, rescue);
    t.diagnostic("Rescue leased 10.0.2.32 and .33 without a gateway" + (withDns ? " and served rescue.test" : " or DNS"));
  });
  assert.equal(await digest(), before, "Rescue modified the Linux state disk");
  t.diagnostic("Read-only Linux state disk SHA-256 unchanged " + before);

  await withLinux(true, async lan => {
    // Challenge the old grant before its owner asks to resume it.
    assert.deepEqual((await lan.bind(rival, {requested:ip(100)})).address, ip(101));
    await lan.reply(lan.send(returning, REQUEST, {requested:local(32), flag:true}), NAK);
    const reboot = lan.send(returning, REQUEST, {requested:ip(100), flag:true});
    assert.deepEqual(await lan.reply(reboot, ACK), ip(100));
    await lan.resolve(returning, ip(100));
    await checkOwner(lan, returning, linux);
    assert.deepEqual((await lan.bind(reserved, {requested:ip(102)})).address, ip(103));
    t.diagnostic("Linux excluded the rival, rejected 10.0.2.32, ACKed 10.42.0.100 and restored the reservation");
  });
});
