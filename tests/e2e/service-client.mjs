import assert from "node:assert/strict";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { createConnection } from "node:net";
import { boot } from "./router-lab.mjs";

// An independent client on one QEMU Unix stream. No tap, host DHCP,
// resolver or emulator user network participates in these transactions.
const client = Buffer.from("52540000130a", "hex");
const router = Buffer.from("525400001201", "hex");
const gateway = Buffer.from([10,42,0,1]);

// The QEMU stream prefixes each Ethernet frame with a big-endian length.
// Broadcast DHCP from 0.0.0.0 until bound, then query the local DNS server.
function datagram(payload, address) {
  const frame = Buffer.alloc(4 + 14 + 20 + 8 + payload.length);
  frame.writeUInt32BE(frame.length - 4);
  if (address) router.copy(frame, 4);
  else frame.fill(255, 4, 10);
  client.copy(frame, 10);
  frame.writeUInt16BE(0x0800, 16);
  const ip = frame.subarray(18);
  ip[0] = 0x45;
  ip.writeUInt16BE(ip.length, 2);
  ip[8] = 64;
  ip[9] = 17;
  if (address) {
    address.copy(ip, 12);
    gateway.copy(ip, 16);
  } else ip.fill(255, 16, 20);
  let sum = 0;
  for (let i = 0; i < 20; i += 2) sum += ip.readUInt16BE(i);
  while (sum > 65535) sum = (sum & 65535) + (sum >>> 16);
  ip.writeUInt16BE(65535 - sum, 10);
  const udp = ip.subarray(20);
  udp.writeUInt16BE(address ? 49156 : 68, 0);
  udp.writeUInt16BE(address ? 53 : 67, 2);
  udp.writeUInt16BE(udp.length, 4);
  payload.copy(udp, 8);
  return frame;
}

async function* responses(socket, lease) {
  let tail = Buffer.alloc(0);
  for await (const chunk of socket) {
    tail = Buffer.concat([tail, chunk]);
    while (tail.length >= 4) {
      const size = tail.readUInt32BE();
      assert(size <= 65535);
      if (tail.length < size + 4) break;
      const frame = tail.subarray(4, size + 4);
      tail = tail.subarray(size + 4);
      if (size < 42 || !frame.subarray(6,12).equals(router)) continue;
      const protocol = frame.readUInt16BE(12);
      if (protocol === 0x0806 && lease.address && frame.readUInt16BE(20) === 2 &&
          frame.subarray(28,32).equals(gateway) && frame.subarray(38,42).equals(lease.address)) {
        yield {port:0, data:frame.subarray(22,28)};
      }
      if (protocol === 0x0806 && lease.address && frame.readUInt16BE(20) === 1 &&
          frame.subarray(38,42).equals(lease.address)) {
        // Answer ARP only for the address this client has acknowledged.
        socket.write(Buffer.from([0,0,0,42, ...router, ...client, 8,6, 0,1,8,0,6,4,0,2,
          ...client, ...lease.address, ...router, ...frame.subarray(28,32)]));
      }
      if (protocol !== 0x0800 || frame[23] !== 17) continue;
      const udp = frame.subarray(14 + (frame[14] & 15) * 4);
      if (udp.length < 8) continue;
      const port = udp.readUInt16BE();
      if (port !== 67 && port !== 53) continue;
      assert.deepEqual(frame.subarray(26,30), gateway);
      assert.equal(udp.readUInt16BE(2), port === 67 ? 68 : 49156);
      assert(udp.readUInt16BE(4) <= udp.length);
      yield {port, data:udp.subarray(8, udp.readUInt16BE(4))};
    }
  }
}

function request(id, offer) {
  const msg = Buffer.alloc(300);
  msg.set([1,1,6,0, 0x4f,0x4c,0x50,0x53, 0,0,0x80,0]);
  client.copy(msg, 28);
  msg.set([99,130,83,99, 53,1,offer ? 3 : 1, 61,id.length,...id, 55,6,1,3,6,58,59,61,
    ...(offer ? [50,4,...offer,54,4,...gateway] : []), 255], 236);
  return datagram(msg);
}

function binding(msg, type, id) {
  assert.equal(msg[0], 2);
  assert.equal(msg.readUInt32BE(4), 0x4f4c5053);
  assert.equal(msg.readUInt32BE(236), 0x63825363);
  assert.deepEqual(msg.subarray(28,34), client);
  const opts = new Map();
  let i = 240;
  while (i < msg.length && msg[i] !== 255) {
    const code = msg[i++];
    if (code === 0) continue;
    const len = msg[i++];
    assert(i + len <= msg.length);
    opts.set(code, Buffer.concat([opts.get(code) || Buffer.alloc(0), msg.subarray(i,i+len)]));
    i += len;
  }
  assert.equal(msg[i], 255);
  assert.deepEqual(opts.get(53), Buffer.from([type]));
  for (const key of [3,6,54]) assert.deepEqual(opts.get(key), gateway);
  assert.deepEqual(opts.get(1), Buffer.from([255,255,255,0]));
  assert([...opts.keys()].indexOf(1) < [...opts.keys()].indexOf(3));
  assert.equal(opts.get(51).readUInt32BE(), 3600);
  if (opts.has(61)) assert.deepEqual(opts.get(61), id);
  const address = msg.subarray(16,20);
  assert.deepEqual(address.subarray(0,3), gateway.subarray(0,3));
  assert(address[3] >= 100 && address[3] <= 150);
  return {address, echo:opts.has(61)};
}

export async function serviceClient(t, identifierType) {
  const dir = await mkdtemp("/tmp/openlepus-dhcp-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const wired = {wan:"eth1", lan:"eth0"};
  const device = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], undefined, {wired});
  await device.expect(/^routing ready wan=eth1 lan=eth0$/);
  const socket = createConnection(dir + "/lan");
  t.after(() => socket.destroy());
  await once(socket, "connect");
  socket.setTimeout(10000, () => socket.destroy(Error("no service reply")));
  const lease = {};
  const stream = responses(socket, lease);
  async function exchange(frame, port) {
    socket.write(frame);
    const {value} = await stream.next();
    assert.equal(value?.port, port);
    return value.data;
  }
  const id = identifierType === 1 ? Buffer.from([1,...client]) :
    Buffer.from([255,0,0,0,1,0,3,0,1,...client]);
  const offer = binding(await exchange(request(id), 67), 2, id);
  const ack = binding(await exchange(request(id, offer.address), 67), 5, id);
  assert.deepEqual(ack.address, offer.address);
  lease.address = ack.address;
  t.diagnostic("DHCP option 61 echoed in OFFER " + offer.echo + ", ACK " + ack.echo);

  // Resolve the router as an ordinary client would after binding. DHCP
  // broadcasts alone do not establish a usable neighbour entry.
  const arp = Buffer.from([0,0,0,42, ...Buffer.alloc(6,255), ...client, 8,6, 0,1,8,0,6,4,0,1,
    ...client, ...lease.address, ...Buffer.alloc(6), ...gateway]);
  assert.deepEqual(await exchange(arp, 0), router);

  const name = Buffer.from("\x05ready\x09openlepus\x04test\x00", "ascii");
  const query = Buffer.from([0x71,1,0,0,0,1,0,0,0,0,0,0,...name,0,16,0,1]);
  const reply = await exchange(datagram(query, lease.address), 53);
  assert.equal(reply.readUInt16BE(), 0x7101);
  assert.equal(reply[3] & 15, 0);
  assert.equal(reply.readUInt16BE(6), 1);
  assert.deepEqual(reply.subarray(-6), Buffer.from("\x05wired", "ascii"));

  // Keep the two known provider differences visible without requiring
  // future providers to reproduce them. See docs/protocols.md.
  const second = Buffer.from([...query, ...name,0,1,0,1]);
  second[1] = 2;
  second[5] = 2;
  const error = await exchange(datagram(second, lease.address), 53);
  assert.equal(error.readUInt16BE(), 0x7102);
  assert([1,5].includes(error[3] & 15));
  t.diagnostic("DNS two-question QUERY response code " + (error[3] & 15));
}
