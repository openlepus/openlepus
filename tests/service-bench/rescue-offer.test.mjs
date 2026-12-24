import assert from "node:assert/strict";
import test from "node:test";
import { client, DISCOVER, OFFER, openDhcp } from "../service-layouts/lab/dhcp-client.mjs";
import { query } from "../service-layouts/lab/dns-wire.mjs";
import { runFirmware } from "./offer-guest.mjs";
import { probe } from "./client-lab.mjs";

const ip = last => Buffer.from([10,0,2,last]);

// An observer reports the policy without installing the offered address.
// A conflicting offer blocks qualification even though the wire test ran.
test("observe an occupied recovery address before requesting a lease", {timeout:30000}, async t => {
  await runFirmware(t, "rescue-dhcp-dns", async dir => {
    const occupant = {client:client(240), address:ip(32), arps:0, echoes:0};
    const scope = {
      mac:Buffer.from("525400000301", "hex"), server:ip(15), dns:ip(15),
      first:ip(32), last:ip(35), mask:Buffer.from([255,255,255,0]),
      leaseSeconds:60, reference:false, occupant,
    };
    const link = await openDhcp(t, dir + "/lan", scope, frame => probe(frame, scope));
    await link.resolve(occupant.client, occupant.address);
    const q = query("rescue.test");
    const reply = await link.dns(occupant.client, occupant.address, q);
    assert.equal(reply.readUInt16BE(), q.readUInt16BE());
    assert.equal(reply.readUInt16BE(6), 1);
    assert.deepEqual(reply.subarray(-4), scope.server);
    const request = link.send(client(241), DISCOVER, {flag:true, requested:occupant.address});
    const offer = await link.reply(request, OFFER);
    const offerMs = performance.now() - request.sentAt;
    t.diagnostic(JSON.stringify({
      occupiedOffered:offer.equals(occupant.address), offerMs,
      arps:occupant.arps, echoes:occupant.echoes,
    }));
  });
});
