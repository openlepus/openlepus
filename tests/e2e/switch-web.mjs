import { crc32 } from "node:zlib";
import { verifyVlans } from "./switch-vlans.mjs";
import { verifyNetwork } from "./switch-network.mjs";
import { verifyDhcp } from "./switch-dhcp.mjs";
// Explicit lab test. The ELF contains the actual page, Wasm and API.
import {
  mkdtempSync,
  existsSync,
  openSync,
  closeSync,
  ftruncateSync,
  writeSync,
  lstatSync,
  readSync,
  unlinkSync,
  rmdirSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { createServer } from "node:net";
import { setTimeout as sleep } from "node:timers/promises";
import { chromium } from "playwright-core";

const elf = process.argv[2];
assert(elf, "Supply the Zephyr ELF");
const reserve = createServer();
reserve.listen(0, "127.0.0.1");
await once(reserve, "listening");
const { port } = reserve.address();
reserve.close();
await once(reserve, "close");
const url = "http://127.0.0.1:" + port;
const args = [
  "-machine",
  "virt,secure=on,gic-version=3",
  "-cpu",
  "cortex-a53",
  "-display",
  "none",
  "-serial",
  "stdio",
  "-monitor",
  "none",
  "-global",
  "virtio-mmio.force-legacy=false",
  "-kernel",
  elf,
];
for (let i = 1; i <= 5; i++) {
  args.push(
    "-netdev",
    "socket,id=p" + i + ",fd=" + (i + 2),
    "-device",
    "virtio-net-device,bus=virtio-mmio-bus." + i + ",netdev=p" + i,
  );
}
args.push(
  "-netdev",
  "user,id=mgmt,restrict=on,hostfwd=tcp:127.0.0.1:" + port + "-10.0.2.15:80",
  "-device",
  "virtio-net-device,bus=virtio-mmio-bus.6,netdev=mgmt,mac=02:00:00:00:00:06",
);
async function until(test) {
  for (let i = 0; i < 100; i++) {
    if (test()) return;
    await sleep(50);
  }
  throw new Error("Guest timeout: " + uart.slice(-400));
}
function broadcast(vid) {
  const frame = Buffer.alloc(vid ? 68 : 64, 0x35);
  frame.writeUInt32BE(frame.length - 4);
  frame.fill(255, 4, 10);
  frame.set([2, 0, 0, 0, 0, 42], 10);
  if (vid) frame.set([0x81, 0, 0, vid], 16);
  frame.writeUInt16BE(0x88b5, vid ? 20 : 16);
  return frame;
}
async function check(from, expected) {
  const before = uart.length;
  peers[from - 1].write(broadcast(0));
  await until(() => uart.slice(before).includes("P4 in="));
  await sleep(120);
  for (let i = 0; i < 5; i++) {
    assert.deepEqual(
      received[i],
      expected[i] === null ? Buffer.alloc(0) : broadcast(expected[i]),
      "P" + (i + 1),
    );
    received[i] = Buffer.alloc(0);
  }
}
let browser;
const serve = process.argv.includes("--serve");
const directory = serve ? dirname(elf) : mkdtempSync(join(tmpdir(), "switch-"));
const media = join(directory, "switch-pflash.raw");
const block = 256 * 1024;
if (!existsSync(media)) {
  const fd = openSync(media, "wx", 0o600);
  ftruncateSync(fd, 64 * 1024 * 1024);
  writeSync(fd, Buffer.alloc(2 * block, 255));
  closeSync(fd);
}
assert(lstatSync(media).isFile() && lstatSync(media).size === 64 * 1024 * 1024);
args.push(
  "-drive",
  "if=pflash,unit=1,format=raw,cache=writethrough,file=" + media.replaceAll(",", ",,"),
);
let guest, peers, received, uart;
async function stop() {
  if (guest && guest.exitCode === null && guest.signalCode === null) {
    const done = once(guest, "exit");
    guest.kill("SIGKILL");
    await done;
  }
}
async function boot() {
  await stop();
  guest = spawn("qemu-system-aarch64", args, {
    stdio: ["pipe", "pipe", "inherit", ...Array(5).fill("pipe")],
  });
  peers = guest.stdio.slice(3);
  received = peers.map(() => Buffer.alloc(0));
  peers.forEach((peer, i) =>
    peer.on("data", (chunk) => (received[i] = Buffer.concat([received[i], chunk]))),
  );
  uart = "";
  guest.stdout.on("data", (data) => (uart = (uart + data).slice(-65536)));
  await until(() => uart.includes("P3 ready"));
}
suite: try {
  await boot();
  console.log("Guest ready", url);
  if (process.argv.includes("--serve")) {
    await Promise.race([once(process, "SIGINT"), once(process, "SIGTERM"), once(guest, "exit")]);
  } else {
    if (process.argv.includes("--vlans-only")) {
      browser = await chromium.launch({ channel: "chrome" });
      try {
        await verifyVlans(browser, url, boot, async (id, wire, ms = 100) => {
          received = peers.map(() => Buffer.alloc(0));
          peers[id - 1].write(wire);
          if (ms === 0) {
            for (let step = 0; step < 500 && received[id - 1].length < 346; step++) await sleep(2);
          } else await sleep(ms);
          return received;
        });
      } catch (error) {
        console.error(uart.slice(-750));
        throw error;
      }
      break suite;
    }
    if (process.argv.includes("--network-only")) {
      browser = await chromium.launch({ channel: "chrome" });
      try {
        await verifyNetwork(
          browser,
          url,
          boot,
          async (wire, ms = 120) => {
            received[0] = Buffer.alloc(0);
            peers[0].write(wire);
            await sleep(ms);
            return received[0];
          },
          () => received[0],
        );
        // Convert the only confirmed record back to the P6 port-only layout.
        await stop();
        const legacy = Buffer.alloc(212);
        const fd = openSync(media, "r+");
        assert.equal(readSync(fd, legacy, 0, 212, 0), 212);
        assert.equal(legacy[3], 3);
        // Simulate a P9 image retaining its original network and inner port CRC.
        legacy[3] = 2;
        legacy[135] = 0;
        legacy.writeUInt32BE(crc32(legacy.subarray(0, 136)), 136);
        legacy.write("SAVE", 140);
        legacy.fill(255, 144);
        writeSync(fd, legacy, 0, 212, 0);
        closeSync(fd);
        await boot();
        const headers = { "X-OpenLepus": "switch" };
        const upgraded = Buffer.from(
          await (await fetch(url + "/switch", { headers })).arrayBuffer(),
        );
        assert.equal(upgraded.readUInt16BE(88), 1);
        assert.equal(upgraded[983], 9);
        assert.deepEqual([...upgraded.subarray(984, 987)], [192, 0, 2]);
        for (let slot = 1; slot < 4; slot++) assert.equal(upgraded[964 + 1224 * slot] & 16, 16);
        console.log("P9 profile recovery verified");
        await stop();
        const oldFd = openSync(media, "r+");
        legacy[3] = 1;
        legacy.fill(255, 116);
        writeSync(oldFd, legacy, 0, 212, 0);
        closeSync(oldFd);
        await boot();
        const snapshot = Buffer.from(
          await (await fetch(url + "/switch", { headers })).arrayBuffer(),
        );
        assert.equal(snapshot.readUInt16BE(88), 1);
        assert.equal(snapshot[983], 1);
        const body = Buffer.alloc(28);
        snapshot.copy(body, 0, 0, 4);
        body[4] = 6;
        snapshot.copy(body, 5, 964, 983);
        snapshot.copy(body, 24, 984, 987);
        body[5] = 7;
        assert.equal((await fetch(url + "/switch", { method: "POST", body, headers })).status, 400);
        body[5] = 3;
        body[6] = body[7];
        assert.equal((await fetch(url + "/switch", { method: "POST", body, headers })).status, 400);
        console.log("P6 recovery and API validation verified");
      } catch (error) {
        console.error(uart.slice(-800));
        throw error;
      }
      break suite;
    }
    let vlanProfile = false;
    await verifyDhcp(
      async (id, wire) => {
        const before = uart.length;
        peers[id - 1].write(wire);
        await until(() => uart.slice(before).includes("P4 in="));
        await sleep(80);
        const response = received[id - 1];
        if (vlanProfile) {
          // VLAN 10 floods the request locally. No DNS answer or VLAN 20 copy.
          assert.equal(id, 1);
          const tagged = Buffer.concat([
            wire.subarray(0, 16),
            Buffer.from([0x81, 0, 0, 10]),
            wire.subarray(16),
          ]);
          tagged.writeUInt32BE(tagged.length - 4);
          assert.deepEqual(received, [Buffer.alloc(0), wire, Buffer.alloc(0), wire, tagged]);
        } else if (wire[4] !== 255) {
          for (const [i, data] of received.entries())
            if (i !== id - 1) assert.equal(data.length, 0);
        }
        received = peers.map(() => Buffer.alloc(0));
        return response;
      },
      async (profile) => {
        guest.stdin.write(profile);
        await until(() => uart.includes("P4 profile=" + profile));
        vlanProfile = profile === "V";
      },
    );
    if (process.argv.includes("--dhcp-only")) break suite;
    await boot();

    browser = await chromium.launch({ channel: "chrome" });
    for (const lang of ["en", "zh"]) {
      const zh = lang === "zh";
      const page = await browser.newPage({
        viewport: zh ? { width: 360, height: 800 } : { width: 1340, height: 940 },
      });
      const errors = [];
      const writes = [];
      page.on("request", (r) => {
        if (r.method() === "POST") writes.push(r.url());
      });
      page.on("pageerror", (err) => errors.push(String(err)));
      page.on("console", (m) => {
        if (m.type() === "error") console.error(m.text());
      });
      page.setDefaultTimeout(6000);
      await page.goto(url + "/?lang=" + lang);
      await page.waitForSelector("#save:enabled");
      assert.equal(await page.locator("h1").innerText(), zh ? "交换机" : "Switch");
      assert(await page.evaluate(() => document.body.scrollWidth <= innerWidth));
      const startFrames = Number(
        await page.locator("#traffic tr:first-child td:first-of-type").innerText(),
      );
      const select = (p) => page.click("#socket" + p);
      async function apply() {
        await page.click("#save");
        await page.click("#confirm");
        await page.getByText(zh ? "已保存到 Flash" : "Saved to flash", { exact: true }).waitFor();
      }
      await page.fill("#pvid", "77");
      await page.click("#save");
      await page.waitForSelector("#confirm:enabled");
      await check(1, [null, null, null, null, null]);
      if (process.env.SWITCH_SCREENSHOTS)
        await page.screenshot({
          path: process.env.SWITCH_SCREENSHOTS + "/trial-" + lang + ".png",
          fullPage: true,
        });
      await page.click("#cancel");
      await page.waitForSelector("#save:enabled");
      assert.equal(await page.inputValue("#pvid"), "1");
      await check(1, [null, 0, 0, 0, 0]);
      const beforeInvalid = writes.length;
      await page.fill("#pvid", "4095");
      await page.click("#save");
      await page.waitForSelector("#note:not(:empty)");
      assert.equal(writes.length, beforeInvalid);
      await page.fill("#pvid", "10");
      await sleep(1300);
      assert.equal(await page.inputValue("#pvid"), "10");
      await apply();
      await check(1, [null, null, null, null, null]);
      await select(2);
      await page.fill("#pvid", "10");
      await apply();
      await select(5);
      await page.selectOption("#mode", "t");
      await page.fill("#pvid", "0");
      await page.fill("#tags", "10, 20");
      await apply();
      await check(1, [null, 0, null, null, 10]);
      await page.getByText("02:00:00:00:00:2a", { exact: true }).waitFor();
      assert.equal(await page.locator("#matrix tr").count(), 3);
      assert.equal(await page.locator("#traffic tr").count(), 5);
      await page.waitForFunction(
        (expected) =>
          Number(document.querySelector("#traffic tr:first-child td:first-of-type").textContent) ===
          expected,
        startFrames + 4,
      );
      assert.equal(await page.locator("#matrix tr:nth-child(2) td:last-child").innerText(), "T");
      if (process.env.SWITCH_SCREENSHOTS)
        await page.screenshot({
          path: process.env.SWITCH_SCREENSHOTS + "/" + lang + ".png",
          fullPage: true,
        });
      for (const p of [1, 2]) {
        await select(p);
        await page.check("#isolated");
        await apply();
      }
      await check(1, [null, null, null, null, 10]);
      await select(1);
      await page.uncheck("#enabled");
      await apply();
      await check(1, [null, null, null, null, null]);
      for (const p of [1, 2, 5]) {
        await select(p);
        await page.selectOption("#mode", "a");
        await page.fill("#pvid", "1");
        await page.uncheck("#isolated");
        await page.check("#enabled");
        await apply();
      }
      await check(1, [null, 0, 0, 0, 0]);
      // Disconnect only this browser. Polling must recover without replaying an edit.
      await page.fill("#pvid", "19");
      const beforeOffline = writes.length;
      await page.context().setOffline(true);
      await page.waitForSelector("#save:disabled");
      await page.waitForFunction(() => !document.querySelector("#health i"));
      await page.context().setOffline(false);
      await page.waitForSelector("#save:enabled");
      assert.equal(await page.inputValue("#pvid"), "19");
      assert.equal(writes.length, beforeOffline);
      await check(1, [null, 0, 0, 0, 0]);
      // An independent client changes the revision while the draft stays open.
      const endpoint = url + "/switch";
      const headers = { "X-OpenLepus": "switch" };
      const api = page.request;
      assert.equal((await api.post(endpoint, { data: Buffer.alloc(24) })).status(), 403);
      const state = await (await api.get(endpoint, { headers })).body();
      assert.equal(state.length, 5860);
      const edit = Buffer.alloc(24);
      state.copy(edit, 0, 0, 4);
      edit[4] = 5;
      edit[5] = 2;
      edit.writeUInt16BE(4095, 6);
      assert.equal((await api.post(endpoint, { headers, data: edit })).status(), 400);
      edit.writeUInt16BE(1, 6);
      assert.equal((await api.post(endpoint, { headers, data: edit })).status(), 200);
      const trialState = await (await api.get(endpoint, { headers })).body();
      const discard = Buffer.alloc(24);
      trialState.copy(discard, 0, 0, 4);
      discard[5] = 2;
      assert.equal((await api.post(endpoint, { headers, data: discard })).status(), 200);
      await page.click("#save");
      await page
        .getByText(zh ? "请重新载入端口配置再编辑。" : "Reload this port before editing again.", {
          exact: true,
        })
        .waitFor();
      await page.click("#reset");
      assert.equal(await page.inputValue("#pvid"), "1");
      assert.deepEqual(errors, []);
      console.log(lang, "verified");
      await page.close();
    }
    // Confirm a trunk, then disable port 2. Check actual tagged forwarding
    // before and after a hard power cut, without reading the Web API first.
    const headers = { "X-OpenLepus": "switch" };
    const endpoint = url + "/switch";
    async function state() {
      const res = await fetch(endpoint, { headers, signal: AbortSignal.timeout(5000) });
      assert.equal(res.status, 200);
      return Buffer.from(await res.arrayBuffer());
    }
    async function post(rev, port, flags, vid = 0, tag = 0, status = 200) {
      const data = Buffer.alloc(24);
      rev.copy(data, 0, 0, 4);
      data[4] = port;
      data[5] = flags;
      data.writeUInt16BE(vid, 6);
      data.writeUInt16BE(tag, 8);
      const res = await fetch(endpoint, {
        headers,
        method: "POST",
        body: data,
        signal: AbortSignal.timeout(5000),
      });
      assert.equal(res.status, status);
      return Buffer.from(await res.arrayBuffer());
    }
    async function save(port, flags, vid, tag) {
      const trial = await post(await state(), port, flags, vid, tag);
      assert(trial.readUInt16BE(24) > 0);
      return post(trial, 0, 1);
    }
    const trunk = [null, 0, 0, 0, 1],
      disabled = [null, null, 0, 0, 1];
    await save(5, 3, 0, 1);
    await check(1, trunk);
    const confirmed = await save(2, 0, 1);
    await check(1, disabled);
    await boot();
    await check(1, disabled);
    const restored = await state();
    assert.equal(restored.readUInt16BE(24), 0);
    for (let p = 0; p < 5; p++) {
      const row = 4 + p * 64;
      assert.deepEqual(restored.subarray(row, row + 20), confirmed.subarray(row, row + 20));
    }
    console.log("confirmed cold boot verified");
    const pending = await post(restored, 2, 2, 1);
    await check(1, trunk);
    await post(pending, 3, 2, 2, 0, 409);
    await boot();
    await check(1, disabled);
    await post(pending, 0, 1, 0, 0, 409);
    console.log("pending power cut verified");

    // A browser starts a trial, closes and never sends another request.
    const page = await browser.newPage();
    await page.goto(url + "/?lang=en");
    await page.click("#socket2");
    await page.check("#enabled");
    await page.click("#save");
    await page.waitForSelector("#confirm:enabled");
    await page.close();
    await check(1, trunk);
    await sleep(16500);
    await check(1, disabled);
    assert.equal((await state()).readUInt16BE(26), 2);
    console.log("autonomous rollback verified");

    // Corrupt only the disposable test medium, with QEMU fully stopped.
    await stop();
    const fd = openSync(media, "r+");
    const records = [Buffer.alloc(212), Buffer.alloc(212)];
    records.forEach((r, i) => assert.equal(readSync(fd, r, 0, r.length, i * block), r.length));
    const newest = records[1].readUInt32BE(4) > records[0].readUInt32BE(4) ? 1 : 0;
    // Reproduce a reset just before programming the final commit word.
    writeSync(fd, Buffer.alloc(4, 255), 0, 4, newest * block + 208);
    closeSync(fd);
    await boot();
    await check(1, trunk);
    await stop();
    const damage = openSync(media, "r+");
    records[newest][10] ^= 1;
    writeSync(damage, records[newest], 0, 212, newest * block);
    closeSync(damage);
    await boot();
    await check(1, trunk);
    await save(2, 0, 1);
    await boot();
    await check(1, disabled);
    console.log("torn marker, CRC fallback and subsequent save verified");
    // Interrupt the inactive block halfway through programming a real save.
    guest.stdin.write("F");
    await until(() => uart.includes("P6 interrupt armed"));
    const faultPage = await browser.newPage();
    await faultPage.goto(url + "/?lang=zh");
    await faultPage.click("#socket2");
    await faultPage.check("#enabled");
    await faultPage.click("#save");
    await faultPage.click("#confirm");
    await faultPage
      .getByText("保存失败，请重试或回滚。", { exact: true })
      .waitFor({ timeout: 6000 });
    await faultPage.close();
    await boot();
    await check(1, disabled);
    console.log("failed save and last confirmed state verified");
  }
} finally {
  await browser?.close();
  await stop();
  if (!serve) {
    unlinkSync(media);
    rmdirSync(directory);
  }
}
