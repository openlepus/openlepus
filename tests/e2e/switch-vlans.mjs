import assert from "node:assert/strict";
import { packet } from "./switch-dhcp.mjs";
import { verifyDns } from "./switch-dns.mjs";
import { http } from "./switch-network.mjs";

// QEMU frames carry a four-byte big-endian length prefix.
function tag(wire, vid) {
  const out = Buffer.concat([
    wire.subarray(0, 16),
    Buffer.from([129, 0, vid >> 8, vid & 255]),
    wire.subarray(16),
  ]);
  out.writeUInt32BE(out.length - 4);
  return out;
}
function strip(data, vid) {
  const packets = [];
  for (let at = 0; at < data.length; ) {
    const len = data.readUInt32BE(at);
    assert.deepEqual([...data.subarray(at + 16, at + 20)], [129, 0, vid >> 8, vid & 255]);
    const frame = Buffer.concat([data.subarray(at, at + 16), data.subarray(at + 20, at + 4 + len)]);
    frame.writeUInt32BE(len - 4);
    packets.push(frame);
    at += 4 + len;
  }
  return Buffer.concat(packets);
}

export async function verifyVlans(browser, url, boot, send) {
  const headers = { "X-OpenLepus": "switch" };
  const state = async (body, status = 200) => {
    const reply = await fetch(url + "/switch", {
      headers,
      method: body ? "POST" : "GET",
      body,
      signal: AbortSignal.timeout(5000),
    });
    assert.equal(reply.status, status);
    return Buffer.from(await reply.arrayBuffer());
  };
  async function post(data, edit, status = 200) {
    data.copy(edit, 0, 0, 4);
    return state(edit, status);
  }
  async function finish(data, action = 1) {
    const edit = Buffer.alloc(24);
    edit[5] = action;
    return post(data, edit);
  }
  async function port(id, vid, tags = []) {
    const edit = Buffer.alloc(24);
    edit[4] = id;
    edit[5] = tags.length ? 3 : 2;
    edit.writeUInt16BE(vid, 6);
    tags.forEach((v, i) => edit.writeUInt16BE(v, 8 + i * 2));
    await finish(await post(await state(), edit));
  }
  function change(snapshot, slot) {
    const edit = Buffer.alloc(28);
    edit[4] = slot + 6;
    const base = 964 + slot * 1224;
    snapshot.copy(edit, 5, base, base + 19);
    snapshot.copy(edit, 24, base + 20, base + 23);
    return edit;
  }
  await port(2, 10);
  await port(3, 20);
  await port(4, 30);
  await port(5, 0, [10, 20, 30]);
  const names = ["openlepus", "office", "sensors", "guest"];
  const servers = [
    [192, 0, 2, 1],
    [192, 168, 10, 1],
    [192, 168, 20, 1],
    [10, 30, 0, 1],
  ];
  for (let i = 1; i <= 3; i++) {
    const zh = i === 2;
    const page = await browser.newPage({
      viewport: zh ? { width: 360, height: 800 } : { width: 1340, height: 940 },
    });
    page.setDefaultTimeout(9000);
    await page.goto(url + "/?lang=" + (zh ? "zh" : "en"));
    await page.selectOption("#scope", String(i));
    await page.check("#enabledScope");
    assert(!(await page.isChecked("#manage")));
    if (i === 1) await page.check("#manage");
    if (i === 3) await page.uncheck("#dns");
    const prefix = servers[i].slice(0, 3).join(".") + ".";
    await page.fill("#lanip", prefix + "1");
    await page.fill("#first", prefix + "100");
    await page.fill("#last", prefix + "199");
    await page.fill("#ttl", String(300 * i));
    await page.fill("#hostname", names[i]);
    assert(await page.evaluate(() => document.body.scrollWidth <= innerWidth));
    await page.click("#netapply");
    await page.waitForSelector("#confirm");
    await page.click("#confirm");
    await page.waitForSelector("#confirm", { state: "hidden" });
    if (process.env.SWITCH_SCREENSHOTS && i !== 3)
      await page.locator("#network").screenshot({
        path: process.env.SWITCH_SCREENSHOTS + "/vlans-" + (zh ? "zh" : "en") + ".png",
      });
    await page.close();
  }
  console.log("four VLAN profiles configured");
  await boot();
  const current = await state();
  const duplicate = change(current, 2);
  duplicate.writeUInt16BE(10, 12);
  await post(current, duplicate, 400);
  duplicate.writeUInt16BE(20, 12);
  duplicate.set([192, 168, 10], 24);
  await post(current, duplicate, 400);
  function link(slot, trunk = false) {
    return async (wire, ms) => {
      const port = trunk ? 5 : slot + 1,
        vid = slot * 10;
      const received = await send(port, trunk ? tag(wire, vid) : wire, ms);
      for (let i = 1; i <= 5; i++) {
        if (i === port) continue;
        if (slot > 0 && wire[4] === 255 && i === (trunk ? slot + 1 : 5))
          assert.deepEqual(received[i - 1], trunk ? wire : tag(wire, vid));
        else assert.equal(received[i - 1].length, 0, "unexpected traffic on P" + i);
      }
      return trunk ? strip(received[4], vid) : received[port - 1];
    };
  }
  const assigned = [];
  for (let slot = 0; slot < 4; slot++) {
    const server = servers[slot],
      exchange = link(slot, slot === 2);
    const offer = await exchange(packet(42, 1, 17, {}, server));
    assert.equal(offer[288], 2);
    const address = offer[65];
    const ack = await exchange(packet(42, 3, 17, { requested: address }, server));
    assert.equal(ack[288], 5);
    assert.deepEqual([...ack.subarray(62, 66)], [...server.slice(0, 3), address]);
    assert(ack.includes(Buffer.from([54, 4, ...server])));
    assert.equal(ack.includes(Buffer.from([6, 4, ...server])), slot !== 3);
    assigned.push(address);
    console.log("same MAC bound", slot, server, address);
  }
  const leases = await state();
  for (let slot = 0; slot < 4; slot++) {
    const offset = 964 + 1224 * slot + 24;
    assert.deepEqual(
      [...leases.subarray(offset, offset + 10)],
      [...servers[slot].slice(0, 3), assigned[slot], 2, 0, 0, 0, 1, 42],
    );
  }
  const mac = [2, 0, 0, 0, 7, 1];
  for (let slot = 1; slot < 4; slot++) {
    const exchange = link(slot, slot === 1);
    await verifyDns(
      (_, wire) => exchange(wire),
      servers[slot],
      mac,
      42,
      assigned[slot],
      slot === 3,
      names[slot],
    );
    await http(
      exchange,
      1,
      names[slot] + ".test",
      slot === 1,
      "/switch",
      servers[slot].slice(0, 3),
      slot,
    );
  }
  await http(link(2), 1, "office.test", false, "/switch", servers[1].slice(0, 3), 1);
  const revise = change(leases, 2);
  revise[5] = 2;
  const trial = await post(leases, revise);
  await http(link(2), 1, "sensors.test", true, "/switch", servers[2].slice(0, 3), 2);
  assert.equal((await link(2)(packet(43, 1, 99, {}, servers[2]))).length, 0);
  assert.equal((await link(1)(packet(43, 1, 99, {}, servers[1])))[288], 2);
  await finish(trial, 2);
  await http(link(2), 1, "sensors.test", false, "/switch", servers[2].slice(0, 3), 2);
  assert.equal((await link(2)(packet(43, 1, 99, {}, servers[2])))[288], 2);
  console.log("VLAN service isolation, management permissions and rollback verified");
  // Exercise all four tables at once, then inspect the complete snapshot.
  const primary = await state(),
    expand = change(primary, 0);
  expand[8] = 199;
  expand.writeUInt16BE(900, 10);
  await finish(await post(primary, expand));
  await boot();
  for (let slot = 0; slot < 4; slot++) {
    const server = servers[slot];
    const addresses = new Set();
    for (let id = 1; id <= 100; id++) {
      const xid = 0x10000 + id;
      const offer = (await send(slot + 1, packet(id, 1, xid, { seconds: 240 }, server), 0))[slot];
      assert.equal(offer[288], 2, "offer " + slot + " " + id);
      const requested = offer[65];
      const ack = (
        await send(slot + 1, packet(id, 3, xid, { requested, seconds: 240 }, server), 0)
      )[slot];
      assert.equal(ack[288], 5);
      assert.deepEqual([...ack.subarray(62, 66)], [...server.slice(0, 3), requested]);
      addresses.add(requested);
    }
    assert.equal(addresses.size, 100);
    assert.equal((await send(slot + 1, packet(101, 1, 1, {}, server)))[slot].length, 0);
    console.log("pool full", server);
  }
  const full = await state();
  for (let slot = 0; slot < 4; slot++) {
    for (let i = 0; i < 100; i++) {
      const at = 964 + slot * 1224 + 24 + 12 * i;
      assert.deepEqual([...full.subarray(at, at + 4)], [...servers[slot].slice(0, 3), 100 + i]);
      assert(full.readUInt16BE(at + 10) > 0);
    }
  }
  console.log("400 simultaneous leases verified");
  const page = await browser.newPage();
  page.setDefaultTimeout(10000);
  await page.goto(url + "/?lang=en");
  for (let slot = 0; slot < 4; slot++) {
    await page.selectOption("#scope", String(slot));
    const rows = page.locator("#leases tr");
    await rows.nth(99).waitFor({ state: "attached" });
    assert.equal(await rows.count(), 100);
    assert.equal(
      await rows.nth(99).locator("td").first().innerText(),
      servers[slot].slice(0, 3).join(".") + ".199",
    );
  }
  await page.close();
  // A trial on a different subnet must not carry over the old leases.
  const moved = change(full, 1);
  moved.set([192, 168, 88], 24);
  const pending = await post(full, moved);
  assert.equal(pending.readUInt32BE(964 + 1224 + 24), 0);
  const restored = await finish(pending, 2);
  assert.equal(restored[964 + 1224 + 24 + 99 * 12 + 3], 199);
}
