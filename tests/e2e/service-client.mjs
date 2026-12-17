import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { client, openDhcp } from "./dhcp-client.mjs";
import { initialWired } from "./wired-settings.mjs";
import { boot, nativeDhcp, servicesProfile } from "./router-lab.mjs";

export async function serviceLan(t, seed = false, layout, {embedded = false} = {}) {
  const dir = await mkdtemp("/tmp/openlepus-dhcp-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const server = Buffer.from([10,42,0,1]);
  const first = Buffer.from([10,42,0,100]), last = Buffer.from([10,42,0,seed ? 103 : 150]);
  if (seed) {
    await mkdir(dir + "/seed");
    await writeFile(dir + "/seed/settings", JSON.stringify({
      ...initialWired, lan:server.join("."), first:first.join("."), last:last.join("."),
    }));
  }
  const wired = {wan:"eth1", lan:"eth0", seed, layout, embedded};
  const device = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], undefined, {wired});
  await device.expect(/^routing ready wan=eth1 lan=eth0$/);
  const scope = {mac:Buffer.from("525400001201", "hex"), server, mask:Buffer.from([255,255,255,0]),
    first, last, spare:Buffer.from([10,42,0,9]), leaseSeconds:3600, router:server, dns:server, durable:true,
    reference:!embedded && !nativeDhcp};
  return {path:dir + "/lan", scope, device, dir, wired};
}

export async function serviceClient(t, identifierType, layout) {
  const {path, scope, device} = await serviceLan(t, false, layout);
  const link = await openDhcp(t, path, scope);
  const peer = client(10, identifierType);
  const {address, ms} = await link.bind(peer);
  t.diagnostic("DHCP option 61 echoed in OFFER and ACK " + !scope.reference);
  t.diagnostic("DISCOVER to ACK and ARP " + ms.toFixed(1) + " ms");

  const name = Buffer.from("\x05ready\x09openlepus\x04test\x00", "ascii");
  const query = Buffer.from([0x71,1,0,0,0,1,0,0,0,0,0,0,...name,0,16,0,1]);
  const reply = await link.dns(peer, address, query);
  assert.equal(reply.readUInt16BE(), 0x7101);
  assert.equal(reply[3] & 15, 0);
  assert.equal(reply.readUInt16BE(6), 1);
  assert.deepEqual(reply.subarray(-6), Buffer.from("\x05wired", "ascii"));

  // Keep the known DNS provider difference visible without requiring
  // future providers to reproduce it. See docs/protocols.md.
  const second = Buffer.from([...query, ...name,0,1,0,1]);
  second[1] = 2;
  second[5] = 2;
  const error = await link.dns(peer, address, second);
  assert.equal(error.readUInt16BE(), 0x7102);
  if (["dns","native"].includes(servicesProfile)) assert.equal(error[3] & 15, 1);
  else assert([1,5].includes(error[3] & 15));
  t.diagnostic("DNS two-question QUERY response code " + (error[3] & 15));
  return device;
}
