import { packet } from "./switch-dhcp.mjs";
import { verifyDns } from "./switch-dns.mjs";
import assert from "node:assert/strict";
import { setTimeout as sleep } from "node:timers/promises";

function checksum(bytes) {
  let sum = 0;
  for (let i = 0; i < bytes.length; i += 2) sum += (bytes[i] << 8) + (bytes[i + 1] ?? 0);
  while (sum > 65535) sum = (sum & 65535) + (sum >>> 16);
  return 65535 - sum;
}
const device = [2, 0, 0, 0, 7, 1],
  client = [2, 0, 0, 0, 9, 1];
function frame(payload, proto, src, dst, mac = client, target = device) {
  const data = Buffer.alloc(38 + payload.length);
  data.writeUInt32BE(data.length - 4);
  data.set(target, 4);
  data.set(mac, 10);
  data.set([8, 0], 16);
  const ip = data.subarray(18);
  ip[0] = 0x45;
  ip.writeUInt16BE(ip.length, 2);
  ip.set([64, proto], 8);
  ip.set(src, 12);
  ip.set(dst, 16);
  ip.writeUInt16BE(checksum(ip.subarray(0, 20)), 10);
  ip.set(payload, 20);
  const pseudo = Buffer.concat([
    ip.subarray(12, 20),
    Buffer.from([0, proto, payload.length >> 8, payload.length & 255]),
    payload,
  ]);
  ip.writeUInt16BE(checksum(pseudo) || 65535, proto === 6 ? 36 : 26);
  return data;
}
let sport = 41000;
function frames(buf) {
  const result = [];
  for (let i = 0; i < buf.length; ) {
    const size = buf.readUInt32BE(i);
    result.push(buf.subarray(i + 4, i + 4 + size));
    i += 4 + size;
  }
  return result;
}
export async function http(
  exchange,
  host,
  name,
  expected = true,
  path = "/switch",
  prefix = [192, 0, 2],
  slot = 0,
) {
  const port = sport++;
  let seq = 1234,
    ack = 0;
  function segment(flags, payload = "") {
    const hlen = flags === 2 ? 24 : 20;
    const tcp = Buffer.alloc(hlen + payload.length);
    if (flags === 2) tcp.set([2, 4, 5, 180], 20);
    tcp.writeUInt16BE(port);
    tcp.writeUInt16BE(80, 2);
    tcp.writeUInt32BE(seq, 4);
    tcp.writeUInt32BE(ack, 8);
    tcp.set([hlen << 2, flags, 0x12, 0], 12);
    tcp.write(payload, hlen);
    return frame(tcp, 6, [...prefix, 50], [...prefix, host]);
  }
  const syn = await exchange(segment(2), 300);
  if (!expected) {
    assert.equal(syn.length, 0);
    return;
  }
  assert(syn.length, "missing LAN SYN-ACK");
  const answer = frames(syn)[0];
  assert.deepEqual([...answer.subarray(0, 12)], [...client, ...device]);
  assert.equal(answer[29], host);
  assert.equal(answer[47] & 18, 18);
  ack = (answer.readUInt32BE(38) + 1) >>> 0;
  seq++;
  await exchange(segment(16), 30);
  const request =
    "GET " +
    path +
    " HTTP/1.1\r\nHost: " +
    name +
    "\r\nX-OpenLepus: switch\r\nConnection: close\r\n\r\n";
  let replies = frames(await exchange(segment(24, request), 120));
  seq += request.length;
  let result = Buffer.alloc(0);
  for (let step = 0; step < 100; step++) {
    let done = false;
    for (const p of replies) {
      if (p.readUInt16BE(36) !== port) continue;
      const skip = (ack - p.readUInt32BE(38)) | 0;
      if (skip < 0) continue;
      const data = p.subarray(34 + (p[46] >> 4) * 4, 14 + p.readUInt16BE(16));
      if (skip > data.length) continue;
      const part = data.subarray(skip);
      result = Buffer.concat([result, part]);
      ack = (ack + part.length + (p[47] & 1)) >>> 0;
      if (p[47] & 1) done = true;
    }
    if (done) break;
    replies = frames(await exchange(segment(16), 35));
  }
  await exchange(segment(17), 50);
  assert.match(result.toString("ascii", 0, 40), /^HTTP\/1.[01] 200/);
  const end = result.indexOf("\r\n\r\n");
  assert(end > 0);
  let body = result.subarray(end + 4);
  const head = result.toString("ascii", 0, end);
  if (/transfer-encoding: chunked/i.test(head)) {
    const parts = [];
    for (;;) {
      const index = body.indexOf("\r\n");
      assert(index > 0);
      const n = parseInt(body.toString("ascii", 0, index), 16);
      if (n === 0) break;
      assert(n > 0 && body.length >= index + 4 + n);
      parts.push(body.subarray(index + 2, index + 2 + n));
      body = body.subarray(index + 4 + n);
    }
    body = Buffer.concat(parts);
  } else {
    assert.equal(body.length, Number(head.match(/content-length: *(\d+)/i)[1]));
  }
  if (path === "/switch") {
    assert.equal(body.length, 5860);
    assert.equal(body[983 + 1224 * slot], host);
  }
  console.log("LAN HTTP verified", host, name, path, body.length);
  return body;
}

export async function verifyNetwork(browser, url, boot, exchange, received) {
  await http(exchange, 1, "openlepus.test");
  const pageBytes = await http(exchange, 1, "openlepus.test", true, "/");
  assert(pageBytes.includes("switch.wasm"));
  assert(WebAssembly.validate(await http(exchange, 1, "openlepus.test", true, "/switch.wasm")));
  const page = await browser.newPage({ viewport: { width: 360, height: 800 } });
  page.setDefaultTimeout(6500);
  page.on("pageerror", (err) => console.log(err.message));
  await page.goto(url + "/?lang=zh");
  await page.waitForSelector("#lanip");
  assert.equal(await page.inputValue("#lanip"), "192.0.2.1");
  await page.fill("#lanip", "192.0.2.102");
  await page.click("#netapply");
  await page.waitForSelector("#netnote:not(:empty)");
  assert.equal(await page.isVisible("#confirm"), false);
  await page.fill("#lanip", "192.0.2.9");
  await page.fill("#first", "192.0.2.120");
  await page.fill("#last", "192.0.2.123");
  await page.fill("#hostname", "edge");
  await page.fill("#ttl", "90");
  if (process.env.SWITCH_SCREENSHOTS)
    await page
      .locator("#network")
      .screenshot({ path: process.env.SWITCH_SCREENSHOTS + "/network-zh.png" });
  await page.click("#netapply");
  await page.waitForSelector("#confirm");
  await http(exchange, 9, "edge.test");
  await http(exchange, 1, "openlepus.test", false);
  await page.click("#confirm");
  await page.getByText("已保存到 Flash", { exact: true }).waitFor();
  await page.close();
  await boot();
  await http(exchange, 9, "edge.test");
  const server = [192, 0, 2, 9];
  const offer = await exchange(packet(1, 1, 811, { seconds: 150 }, server));
  const assigned = offer[65];
  assert(assigned >= 120 && assigned <= 123);
  const grant = await exchange(packet(1, 3, 811, { requested: assigned, seconds: 150 }, server));
  assert.equal(grant[288], 5);
  assert.equal(grant[65], assigned);
  assert(grant.includes(Buffer.from([51, 4, 0, 0, 0, 90])));
  assert(grant.includes(Buffer.from([6, 4, ...server])));
  const dnsExchange = (_, wire) => exchange(wire);
  await verifyDns(dnsExchange, server, device, 1, assigned, false, "edge");
  const settings = await browser.newPage();
  settings.setDefaultTimeout(7000);
  await settings.goto(url + "/?lang=en");
  await settings
    .locator("#leases")
    .getByText("192.0.2." + assigned, { exact: true })
    .waitFor();
  assert.equal(await settings.inputValue("#hostname"), "edge");
  assert.equal(await settings.inputValue("#ttl"), "90");
  if (process.env.SWITCH_SCREENSHOTS)
    await settings
      .locator("#network")
      .screenshot({ path: process.env.SWITCH_SCREENSHOTS + "/network-en.png" });
  await settings.uncheck("#dns");
  await settings.uncheck("#dhcp");
  await settings.click("#netapply");
  await settings.waitForSelector("#confirm");
  assert.equal((await exchange(packet(1, 1, 811, {}, server))).length, 0);
  await verifyDns(dnsExchange, server, device, 1, assigned, true, "edge");
  await settings.click("#cancel");
  await settings.waitForSelector("#confirm", { state: "hidden" });
  await verifyDns(dnsExchange, server, device, 1, assigned, false, "edge");
  console.log("configured pool, lease view, DNS, service stop and revert verified");
  await settings.check("#autoip");
  await settings.click("#netapply");
  await settings.waitForSelector("#confirm");
  await sleep(350);
  const discover = frames(received()).find((p) => p[284] === 1);
  assert(discover, "missing management DHCP discover");
  const xid = discover.readUInt32BE(46);
  function deliver(kind) {
    const payload = Buffer.alloc(308);
    payload.set([0, 67, 0, 68, 1, 52], 0);
    const bootp = payload.subarray(8);
    bootp.set([2, 1, 6, 0]);
    bootp.writeUInt32BE(xid, 4);
    bootp.set([192, 0, 2, 77], 16);
    bootp.set(device, 28);
    bootp.set(
      [
        99,
        130,
        83,
        99,
        53,
        1,
        kind,
        54,
        4,
        192,
        0,
        2,
        50,
        1,
        4,
        255,
        255,
        255,
        0,
        51,
        4,
        0,
        0,
        0,
        60,
        255,
      ],
      236,
    );
    return exchange(frame(payload, 17, [192, 0, 2, 50], [255, 255, 255, 255]));
  }
  const request = frames(await deliver(2))[0];
  assert.equal(request[284], 3);
  assert.equal(request.readUInt32BE(46), xid);
  await deliver(5);
  await settings.getByText("VLAN 1 · 192.0.2.77", { exact: true }).waitFor();
  await http(exchange, 77, "edge.test");
  await settings.click("#cancel");
  await settings.waitForSelector("#confirm", { state: "hidden" });
  await http(exchange, 9, "edge.test");
  console.log("DHCP management client verified");
  await settings.fill("#lanvid", "10");
  await settings.click("#netapply");
  await settings.waitForSelector("#confirm");
  await settings.close();
  await http(exchange, 9, "edge.test", false);
  await sleep(16500);
  await http(exchange, 9, "edge.test");
  console.log("management VLAN lockout and automatic recovery verified");
}
