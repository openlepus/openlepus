// Explicit lab test. The ELF contains the actual page, Wasm and API.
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
const guest = spawn("qemu-system-aarch64", args, {
  stdio: ["pipe", "pipe", "inherit", ...Array(5).fill("pipe")],
});
const peers = guest.stdio.slice(3);
const received = peers.map(() => Buffer.alloc(0));
peers.forEach((peer, i) =>
  peer.on("data", (chunk) => (received[i] = Buffer.concat([received[i], chunk]))),
);
let uart = "";
guest.stdout.on("data", (data) => (uart = (uart + data).slice(-65536)));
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
try {
  await until(() => uart.includes("P3 ready"));
  console.log("Guest ready", url);
  if (process.argv.includes("--serve")) {
    await Promise.race([once(process, "SIGINT"), once(process, "SIGTERM"), once(guest, "exit")]);
  } else {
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
        await page.getByText(zh ? "更改已应用" : "Changes applied", { exact: true }).waitFor();
      }
      await page.fill("#pvid", "4095");
      await page.click("#save");
      await page.waitForSelector("#note:not(:empty)");
      assert.equal(writes.length, 0);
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
        startFrames + 2,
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
      assert.equal(state.length, 964);
      const edit = Buffer.alloc(24);
      state.copy(edit, 0, 0, 4);
      edit[4] = 5;
      edit[5] = 2;
      edit.writeUInt16BE(4095, 6);
      assert.equal((await api.post(endpoint, { headers, data: edit })).status(), 400);
      edit.writeUInt16BE(1, 6);
      assert.equal((await api.post(endpoint, { headers, data: edit })).status(), 200);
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
  }
} finally {
  await browser?.close();
  guest.kill();
}
