import assert from "node:assert/strict";
import { errorMonitor, once } from "node:events";
import { createConnection, createServer } from "node:net";

// Preserve the original error and its normal propagation, including
// unhandled errors on switch sockets and failures while awaiting a reply.
function identify(socket, role, phase) {
  socket.on(errorMonitor, error => {
    console.error(`${role} ${phase()} rx=${socket.bytesRead} tx=${socket.bytesWritten} ${error.code}`);
  });
}

// Share the router's isolated Unix stream between the forwarding guest
// and a second DHCP client. Never interleave partial Ethernet frames.
function frames(socket, send) {
  let tail = Buffer.alloc(0);
  socket.on("data", chunk => {
    tail = Buffer.concat([tail, chunk]);
    while (tail.length >= 4) {
      const n = tail.readUInt32BE();
      assert(n >= 14 && n <= 65535);
      if (tail.length < 4 + n) break;
      send(tail.subarray(0, 4 + n));
      tail = tail.subarray(4 + n);
    }
  });
}

export async function shareLan(guest, dir, ...peerMacs) {
  const router = createConnection(dir + "/switch");
  const phase = () => guest.phase;
  identify(router, "switch/router", phase);
  const peers = new Map();
  const servers = [];
  guest.stopping.addEventListener("abort", () => {
    for (const server of servers) server.close();
    for (const peer of peers.keys()) peer.destroy();
    router.destroy();
  }, {once:true});
  await once(router, "connect");
  for (const name of ["lan", "peer"]) {
    const server = createServer(peer => {
      identify(peer, "switch/" + name, phase);
      peers.set(peer, name === "peer" ? peerMacs : [Buffer.from("525400000202","hex")]);
      peer.once("close", () => peers.delete(peer));
      frames(peer, frame => router.write(frame));
    }).listen(dir + "/" + name);
    servers.push(server);
    await once(server, "listening");
  }
  frames(router, frame => {
    for (const [peer, addresses] of peers) {
      if ((frame[4] & 1) || addresses.some(mac => frame.subarray(4, 10).equals(mac))) peer.write(frame);
    }
  });
  return () => {
    const entry = [...peers].find(([, addresses]) => addresses === peerMacs);
    assert(entry, "test client was not attached");
    peers.delete(entry[0]);
    entry[0].destroy();
  };
}

export const DISCOVER = 1, OFFER = 2, REQUEST = 3, DECLINE = 4, ACK = 5, NAK = 6, RELEASE = 7, INFORM = 8;
const all = Buffer.alloc(4, 255), zero = Buffer.alloc(4), broadcast = Buffer.alloc(6, 255);
const parameters = [1,3,6,58,59,61];

export function client(n, type = 1) {
  const mac = Buffer.from([0x52,0x54,0,0,0x13,n]);
  // RFC 4361: IAID followed by a DUID-LL.
  const id = type === 255 ? Buffer.from([255,0,0,0,n,0,3,0,1,...mac]) :
    type === 1 ? Buffer.from([1,...mac]) : undefined;
  return {mac, id};
}

// QEMU's Unix stream prefixes each Ethernet frame with a big-endian length.
export function datagram(payload, client, source, mac, target, from = 68, to = 67) {
  const frame = Buffer.alloc(4 + 14 + 20 + 8 + payload.length);
  frame.writeUInt32BE(frame.length - 4);
  mac.copy(frame, 4);
  client.mac.copy(frame, 10);
  frame.writeUInt16BE(0x0800, 16);
  const ip = frame.subarray(18);
  ip[0] = 0x45;
  ip.writeUInt16BE(ip.length, 2);
  ip[8] = 64;
  ip[9] = 17;
  source.copy(ip, 12);
  target.copy(ip, 16);
  let sum = 0;
  for (let i = 0; i < 20; i += 2) sum += ip.readUInt16BE(i);
  while (sum > 65535) sum = (sum & 65535) + (sum >>> 16);
  ip.writeUInt16BE(65535 - sum, 10);
  const udp = ip.subarray(20);
  udp.writeUInt16BE(from, 0);
  udp.writeUInt16BE(to, 2);
  udp.writeUInt16BE(udp.length, 4);
  payload.copy(udp, 8);
  return frame;
}

async function* responses(socket, {mac, server, upstream, resolver}, active, observe) {
  let tail = Buffer.alloc(0);
  for await (const chunk of socket) {
    tail = Buffer.concat([tail, chunk]);
    while (tail.length >= 4) {
      const size = tail.readUInt32BE();
      assert(size <= 65535);
      if (tail.length < size + 4) break;
      const frame = tail.subarray(4, size + 4);
      tail = tail.subarray(size + 4);
      if (size < 42) continue;
      // The isolated benchmark can model a static LAN peer for address
      // checks. It shares this reader with the DHCP and DNS clients.
      const response = observe?.(frame);
      if (response) socket.write(response);
      const protocol = frame.readUInt16BE(12);
      if (protocol === 0x0806) {
        const target = frame.subarray(38,42);
        const client = active.get(target.readUInt32BE());
        if (!client || !frame.subarray(6,12).equals(mac)) continue;
        if (frame.readUInt16BE(20) === 2 && frame.subarray(28,32).equals(server)) {
          yield {port:0, data:frame.subarray(22,28), target};
        } else if (frame.readUInt16BE(20) === 1) {
          socket.write(Buffer.from([0,0,0,42, ...mac, ...client.mac, 8,6, 0,1,8,0,6,4,0,2,
            ...client.mac, ...target, ...mac, ...frame.subarray(28,32)]));
        }
      }
      if (protocol !== 0x0800 || frame[23] !== 17) continue;
      const udp = frame.subarray(14 + (frame[14] & 15) * 4);
      if (udp.length < 8) continue;
      const port = udp.readUInt16BE();
      const request = resolver && udp.readUInt16BE(2) === 53;
      if (!request && port !== 67 && port !== 53) continue;
      assert.deepEqual(frame.subarray(6,12), mac);
      const source = frame.subarray(26,30), target = frame.subarray(30,34);
      // Only the isolated WAN peer accepts requests. A direct DNS query
      // across NAT keeps the upstream address on the reply to the LAN.
      if (request) {
        assert.deepEqual(source, server);
        assert.deepEqual(target, resolver);
      } else {
        if (port !== 53 || !upstream || !source.equals(upstream)) assert.deepEqual(source, server);
        assert.equal(udp.readUInt16BE(2), port === 67 ? 68 : 49156);
      }
      assert(udp.readUInt16BE(4) <= udp.length);
      yield {port, data:udp.subarray(8, udp.readUInt16BE(4)), ttl:frame[22],
        destination:frame.subarray(0,6), source, target};
    }
  }
}

function message({client, type, xid, ciaddr, requested, selected, flag, list = parameters, split, invalid, seconds, maxSize, hostname}) {
  const msg = Buffer.alloc(236);
  msg.set([1,1,6]);
  msg.writeUInt32BE(xid, 4);
  if (flag) msg[10] = 0x80;
  ciaddr?.copy(msg, 12);
  client.mac.copy(msg, 28);
  const options = [99,130,83,99, 53,1,type];
  const id = client.id;
  if (split) {
    // RFC 3396 order is options, file, sname (not physical byte order).
    options.push(52,1,3, 61,3,...id.subarray(0,3), 224,2,7,8, 61,1,id[3]);
    msg.set([61,3,...id.subarray(4,7),255], 108);
    msg.set([61,id.length - 7,...id.subarray(7),255], 44);
  } else if (id) {
    for (let offset = 0; offset < id.length; offset += 255) {
      const part = id.subarray(offset, offset + 255);
      options.push(61,part.length,...part);
    }
  }
  if (maxSize) options.push(57,2,maxSize >>> 8,maxSize & 255);
  if (hostname !== undefined) {
    const bytes = Buffer.from(hostname);
    assert(bytes.length > 0 && bytes.length <= 255);
    options.push(12,bytes.length,...bytes);
  }
  if (requested) options.push(50,4,...requested);
  if (selected) options.push(54,4,...selected);
  if (type !== RELEASE && type !== DECLINE) options.push(55,list.length,...list);
  if (seconds) {
    const duration = Buffer.alloc(4);
    duration.writeUInt32BE(seconds);
    options.push(51,4,...duration);
  }
  if (invalid) options.push(50,3,1,2,3);
  options.push(255);
  return Buffer.concat([msg, Buffer.from(options)], Math.max(300, msg.length + options.length));
}

function options(msg) {
  const fields = new Map();
  function append(bytes) {
    let i = 0;
    while (i < bytes.length && bytes[i] !== 255) {
      const code = bytes[i++];
      if (code === 0) continue;
      const len = bytes[i++];
      assert(i + len <= bytes.length);
      fields.set(code, Buffer.concat([fields.get(code) || Buffer.alloc(0), bytes.subarray(i,i+len)]));
      i += len;
    }
    assert.equal(bytes[i], 255);
  }
  append(msg.subarray(240));
  const overload = fields.get(52)?.[0] || 0;
  if (overload & 1) append(msg.subarray(108,236));
  if (overload & 2) append(msg.subarray(44,108));
  return fields;
}

function verify(scope, request, packet, type, lease = request) {
  const {server, mask, router, dns, first, last, leaseSeconds, reference} = scope;
  const {client, ciaddr, flag, list = parameters} = request;
  const msg = packet.data;
  assert.deepEqual(msg.subarray(0,3), Buffer.from([2,1,6]));
  assert.equal(msg.readUInt32BE(4), request.xid);
  assert.equal(msg.readUInt32BE(236), 0x63825363);
  assert.deepEqual(msg.subarray(28,34), client.mac);
  const opts = options(msg);
  assert.deepEqual(opts.get(53), Buffer.from([type]));
  assert.deepEqual(opts.get(54), server);
  // The pinned dnsmasq omits option 61 even when explicitly requested.
  assert.deepEqual(opts.get(61), reference ? undefined : client.id, "client identifier echo");
  const address = msg.subarray(16,20);
  const flooded = type === NAK || (!ciaddr && flag);
  assert.deepEqual(packet.destination, flooded ? broadcast : client.mac);
  assert.deepEqual(packet.target, flooded ? all : ciaddr || address);
  if (type === NAK || request.type === INFORM) {
    assert.deepEqual(address, zero);
    for (const key of [51,58,59]) assert(!opts.has(key));
    if (type === NAK) return;
  } else {
    assert(address.compare(first) >= 0 && address.compare(last) <= 0, "outside DHCP scope");
    if (type === ACK) assert.deepEqual(address, ciaddr || request.requested);
    for (const key of [51,58,59]) assert.equal(opts.get(key)?.length, 4);
    const seconds = lease.seconds ?? leaseSeconds;
    const granted = opts.get(51).readUInt32BE();
    if (!reference && type === ACK && (scope.durable || request.retry)) {
      // Both the initial disk sync and a replay can cross a whole-second
      // boundary. Keep the advertised lifetime inside the original grant.
      const elapsed = Math.ceil((performance.now() - lease.sentAt) / 1000);
      assert(seconds - elapsed <= granted && granted <= seconds);
    } else assert.equal(granted, reference ? Math.max(120, seconds) : seconds);
    const renewal = opts.get(58).readUInt32BE(), rebinding = opts.get(59).readUInt32BE();
    assert(0 < renewal && renewal < rebinding && rebinding < granted);
    // dnsmasq varies the timers on renewal.
    if (!reference || !ciaddr) {
      assert.equal(renewal, Math.floor(granted / 2));
      assert.equal(rebinding, Math.floor(granted * 7 / 8));
    }
  }
  for (const [code, expected] of [[1,mask],[3,router],[6,dns]]) {
    assert.deepEqual(opts.get(code), list.includes(code) ? expected : undefined);
  }
  if (opts.has(1) && opts.has(3)) assert([...opts.keys()].indexOf(1) < [...opts.keys()].indexOf(3));
  return address;
}

// No tap, host DHCP, resolver, browser or emulator user network. The caller
// supplies the isolated link and scope, including any router and DNS options.
export async function openDhcp(t, path, scope, observe) {
  const {mac, server} = scope;
  const socket = createConnection({path});
  let phase = "connecting";
  identify(socket, "dhcp-client", () => phase);
  function close() {
    phase = "disconnect";
    socket.destroy();
  }
  // Both ends of an attached peer must close in the same turn. Otherwise
  // unread frames can reset the client before its later test cleanup.
  if (scope.stopping) scope.stopping.addEventListener("abort", close, {once:true});
  else t.after(close);
  await once(socket, "connect");
  phase = "active";
  const active = new Map();
  const stream = responses(socket, scope, active, observe);
  let pending, serial = 0x4f4c5000;
  async function take(timeout = 10000) {
    // Preserve an outstanding read across silence checks. A late reply must
    // still be inspected before the next transaction can pass.
    pending ??= stream.next();
    let timer;
    try {
      const result = await Promise.race([pending, new Promise(r => { timer = setTimeout(r, timeout); })]);
      if (!result) return;
      assert(!result.done, "isolated LAN closed");
      pending = undefined;
      return result.value;
    } finally {
      clearTimeout(timer);
    }
  }
  async function receive(port, timeout) {
    const packet = await take(timeout);
    assert(packet, "no reply from service port " + port);
    assert.equal(packet.port, port, "unexpected service reply");
    return packet;
  }
  function transmit(req) {
    const dst = req.unicast ? mac : broadcast;
    socket.write(datagram(message(req), req.client, req.ciaddr || zero, dst, req.unicast ? server : all));
    return req;
  }
  function send(client, type, fields = {}) {
    return transmit({xid:++serial, ...fields, client, type, sentAt:performance.now()});
  }
  async function reply(req, type, lease) {
    const packet = await receive(67, scope.timeout);
    return verify(scope, req, packet, type, lease);
  }
  async function resolve(client, address) {
    active.set(address.readUInt32BE(), client);
    socket.write(Buffer.from([0,0,0,42, ...broadcast, ...client.mac, 8,6, 0,1,8,0,6,4,0,1,
      ...client.mac, ...address, ...Buffer.alloc(6), ...server]));
    const arp = await receive(0, scope.timeout);
    assert.deepEqual(arp.target, address);
    assert.deepEqual(arp.data, mac);
  }
  async function bind(client, fields = {}) {
    const start = performance.now();
    const discover = send(client, DISCOVER, {flag:true, ...fields});
    const requested = await reply(discover, OFFER);
    const request = send(client, REQUEST, {...discover, requested, selected:server});
    const address = await reply(request, ACK);
    await resolve(client, address);
    const ms = performance.now() - start;
    if (scope.timeout) assert(ms < scope.timeout, "lease exchange took " + ms + " ms");
    return {address, ms, request};
  }
  function sendDns(client, address, query, target = server) {
    socket.write(datagram(query, client, address, mac, target, 49156, 53));
  }
  async function dns(client, address, query, target = server) {
    sendDns(client, address, query, target);
    const packet = await receive(53, scope.timeout);
    assert.deepEqual(packet.source, target);
    assert.deepEqual(packet.destination, client.mac);
    assert.deepEqual(packet.target, address);
    return packet.data;
  }
  return {send, reply, resolve, bind, dns, sendDns, take,
    replyDns(client, packet, data) {
      assert(scope.resolver && packet.target.equals(scope.resolver));
      socket.write(datagram(data, client, scope.resolver, mac, server, 53, packet.port));
    },
    async disconnect() {
      const closed = once(socket, "close");
      close();
      await closed;
    },
    verify(req, packet, type) { return verify(scope, req, packet, type); },
    resend(req) { return transmit({...req, retry:true}); },
    forget(address) { active.delete(address.readUInt32BE()); },
    async quiet() { assert.equal(await take(600), undefined, "unexpected service reply"); },
    async batch(requests, type) {
      const results = new Map();
      while (results.size < requests.length) {
        const packet = await receive(67, scope.timeout);
        const req = requests.find(r => r.xid === packet.data.readUInt32BE(4));
        assert(req && !results.has(req), "unexpected or duplicate transaction");
        results.set(req, verify(scope, req, packet, type));
      }
      return requests.map(r => results.get(r));
    },
  };
}
