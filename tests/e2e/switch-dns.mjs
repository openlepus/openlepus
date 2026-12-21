// A wire client independent of the guest's MoonBit DNS and UDP codecs.
import assert from "node:assert/strict";

function checksum(bytes) {
  let sum = 0;
  for (let i = 0; i < bytes.length; i += 2) sum += (bytes[i] << 8) + (bytes[i + 1] ?? 0);
  while (sum > 65535) sum = (sum & 65535) + (sum >>> 16);
  return 65535 - sum;
}

function udpChecksum(ip) {
  const udp = ip.subarray(20);
  return checksum(Buffer.concat([ip.subarray(12, 20), Buffer.from([0, 17, udp[4], udp[5]]), udp]));
}

function query(name, type) {
  const labels = name.split(".").flatMap((label) => [label.length, ...Buffer.from(label)]);
  return Buffer.from([0x13, 0x57, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, ...labels, 0, 0, type, 0, 1]);
}

export async function verifyDns(
  exchange,
  server,
  mac,
  id,
  address,
  isolated = false,
  label = "OpenLepus",
) {
  const client = [2, 0, 0, 0, 1, id];
  const source = [...server.slice(0, 3), address];
  async function ask(question, damage = () => {}) {
    const wire = Buffer.alloc(46 + question.length);
    wire.writeUInt32BE(wire.length - 4);
    wire.set(mac, 4);
    wire.set(client, 10);
    wire.set([8, 0], 16);
    const ip = wire.subarray(18);
    ip[0] = 0x45;
    ip.writeUInt16BE(ip.length, 2);
    ip.set([64, 17], 8);
    ip.set(source, 12);
    ip.set(server, 16);
    ip.set([0xc0, 0x01, 0, 53], 20);
    ip.writeUInt16BE(ip.length - 20, 24);
    ip.set(question, 28);
    ip.writeUInt16BE(udpChecksum(ip) || 65535, 26);
    damage(ip);
    ip.writeUInt16BE(checksum(ip.subarray(0, 20)), 10);
    const reply = await exchange(id, wire);
    if (!reply.length) return null;
    assert.equal(reply.readUInt32BE(), reply.length - 4);
    assert.deepEqual([...reply.subarray(4, 18)], [...client, ...mac, 8, 0]);
    const packet = reply.subarray(18, 18 + reply.readUInt16BE(20));
    assert.equal(packet.length, packet.readUInt16BE(2));
    assert.equal(checksum(packet.subarray(0, 20)), 0);
    assert.deepEqual([...packet.subarray(12, 24)], [...server, ...source, 0, 53, 0xc0, 1]);
    assert.equal(packet.readUInt16BE(24), packet.length - 20);
    assert.notEqual(packet.readUInt16BE(26), 0);
    assert.equal(udpChecksum(packet), 0);
    return packet.subarray(28);
  }
  const a = query(label + ".test", 1);
  if (isolated) {
    assert.equal(await ask(a), null);
    return;
  }
  for (const [q, flags, count] of [
    [a, 0x8500, 1],
    [query(label.toLowerCase() + ".test", 28), 0x8500, 0],
    [query("missing.test", 1), 0x8503, 0],
    [query("outside.example", 1), 0x8105, 0],
  ]) {
    const reply = await ask(q);
    assert(reply, "missing DNS response");
    const expected = Buffer.from(q);
    expected.writeUInt16BE(flags, 2);
    expected.writeUInt16BE(count, 6);
    assert.deepEqual(reply.subarray(0, q.length), expected);
    assert.deepEqual(
      [...reply.subarray(q.length)],
      count ? [0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 30, 0, 4, ...server] : [],
    );
  }
  const bad = Buffer.from(a);
  bad[5] = 2;
  assert.deepEqual([...(await ask(bad))], [0x13, 0x57, 0x81, 1, 0, 0, 0, 0, 0, 0, 0, 0]);
  assert.equal(await ask(a, (ip) => (ip[26] ^= 1)), null);
  assert.equal(await ask(a, (ip) => (ip[6] = 32)), null);
  assert.equal(await ask(a, (ip) => ip[25]--), null);
  assert.equal(
    await ask(a, (ip) => {
      ip[19] = 2;
      ip.writeUInt16BE(0, 26);
    }),
    null,
  );
  assert.equal(
    await ask(a, (ip) => {
      ip[12] = 198;
      ip.writeUInt16BE(0, 26);
    }),
    null,
  );
  assert(await ask(a, (ip) => ip.writeUInt16BE(0, 26)));
  console.log(
    "DHCP-advertised DNS, local A, NODATA, NXDOMAIN, REFUSED, FORMERR and UDP validation verified",
  );
}
