import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, open, rm } from "node:fs/promises";
import { loopbackPort } from "./loopback.mjs";
import { connect } from "node:net";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { chromium } from "playwright-core";
import { buildPath } from "./artifacts.mjs";

async function disk(path, kind) {
  const image = await open(path, "wx");
  try {
    const bytes = 145 * 1024 * 1024;
    await image.truncate(kind === "large" ? 2**40 : kind === "small" ? 1048576 : bytes);
    if (kind === "middle") await image.write(Buffer.of(1), 0, 1, bytes / 2);
    if (kind === "tail") await image.write(Buffer.of(1), 0, 1, bytes - 1);
    if (!["old", "damaged", "recognized"].includes(kind)) return;
    const mbr = Buffer.alloc(512);
    for (const [index, [start, count]] of [[2048,32768],[34816,65536],[100352,196608]].entries()) {
      const offset = 446 + index * 16;
      mbr[offset + 4] = 0x83;
      mbr.writeUInt32LE(start, offset + 8);
      mbr.writeUInt32LE(count, offset + 12);
    }
    mbr.writeUInt16LE(0xaa55,510);
    await image.write(mbr, 0, 512, 0);
    await image.write(kind === "old" ? "MNR2virt-a64" : "OLRCvirt-a64", 512 * 10);
    if (kind === "recognized") {
      const header = Buffer.alloc(512);
      header.write("OLST");
      header.writeUInt32LE(512,4);
      header.writeUInt32LE(512,8);
      header.write("virt-a64",12);
      await image.write(header,0,512,97 * 1048576);
    }
  } finally { await image.close(); }
}

async function verifyMedia(path, count) {
  const socket = connect(path);
  socket.setTimeout(5000, () => socket.destroy(new Error("QMP timeout")));
  try {
    const lines = createInterface({input:socket})[Symbol.asyncIterator]();
    assert(JSON.parse((await lines.next()).value).QMP);
    async function query(execute) {
      socket.write(JSON.stringify({execute})+"\n");
      for (;;) {
        const response = JSON.parse((await lines.next()).value);
        if (!response.event) return response.return;
      }
    }
    await query("qmp_capabilities");
    const devices = await query("query-block");
    assert.equal(devices.length,count);
    for (const device of devices) assert.equal(device.inserted.ro,true);
    if (!count) assert.deepEqual(await query("query-named-block-nodes"),[]);
    const stats = await query("query-blockstats");
    return stats.reduce((sum, device) => sum + device.stats.rd_bytes, 0);
  } finally { socket.destroy(); }
}

const cases = [
  [[], "missing", "未检测到系统盘", "No system disk detected"],
  [["blank"], "blank", "空白系统盘", "Blank system disk"],
  [["damaged"], "damaged", "两个系统槽均无有效镜像头", "Neither slot has a valid image header"],
  [["recognized"], "recognized", "已识别系统布局，尚未验证镜像", "Layout recognized, images unverified"],
  [["large"], "unsupported"], [["middle"],"unsupported"],
  [["small"], "unsupported"], [["tail"], "unsupported"], [["old"], "unsupported"],
  [["blank","blank"], "multiple", "检测到多个磁盘", "Multiple disks detected"],
];

for (const [kinds, state, zh = "不支持的磁盘布局", en = "Unsupported disk layout"] of cases) {
  test("embedded Rescue with "+(kinds.join("+") || "no disk"), { timeout: 60000 }, async t => {
    const dir = await mkdtemp("/tmp/openlepus-rescue-");
    const port = await loopbackPort();
    const args = ["-machine","virt,acpi=off","-cpu","cortex-a57","-accel","tcg","-m","512",
      "-nodefaults","-display","none","-serial","stdio","-monitor","none","-no-reboot",
      "-bios",process.env.OPENLEPUS_UBOOT || buildPath("rescue.bin"),"-qmp","unix:"+dir+"/qmp,server=on,wait=off",
      "-netdev","user,id=lan,restrict=on,hostfwd=tcp:127.0.0.1:"+port+"-10.0.2.15:80",
      "-device","virtio-rng-device","-device","virtio-net-device,netdev=lan"];
    for (const [i, kind] of kinds.entries()) {
      const path = dir+"/"+i+".img";
      await disk(path,kind);
      args.push("-drive","if=none,id=d"+i+",file="+path+",format=raw,readonly=on",
        "-device","virtio-blk-device,drive=d"+i);
    }
    const vm = spawn("qemu-system-aarch64",args,{stdio:["ignore","pipe","inherit"]});
    const closed = once(vm,"close");
    let log = "";
    vm.stdout.on("data", chunk => {log += chunk;});
    let browser;
    t.after(async () => {
      vm.kill("SIGKILL");
      await closed;
      await browser?.close();
      await rm(dir,{recursive:true, force:true});
    });
    for (let i=0; i<300 && vm.exitCode===null && !log.includes("lwIP listening"); i++) await delay(100);
    assert.match(log,/booting embedded Rescue EFI/);
    assert.match(log,/lwIP listening/);
    const initial = await verifyMedia(dir+"/qmp",kinds.length);
    t.diagnostic("Boot read " + initial + " bytes including U-Boot probes");
    assert(initial < 1024 * 1024);
    browser = await chromium.launch({channel:"chrome"});
    const page = await browser.newPage({viewport:{width:390,height:844}});
    const origin = "http://127.0.0.1:"+port;
    const external = [];
    await page.route("**/*", route => {
      const url = new URL(route.request().url());
      if (url.origin === origin) return route.continue();
      external.push(url.href);
      return route.abort();
    });
    assert.equal((await page.goto(origin)).status(),200);
    await page.locator('#activity[data-state="idle"]').waitFor({state:"attached"});
    if (kinds.length === 1 && ["blank","middle"].includes(kinds[0])) {
      assert.equal(await page.locator("h1").getAttribute("data-state"),"unverified");
      await page.locator("#language").click();
      await page.waitForURL(origin+"/en");
      await page.locator('#activity[data-state="idle"]').waitFor({state:"attached"});
      assert.equal(await page.locator("h1").textContent(),"No known layout detected");
      const observer = await browser.newPage();
      await observer.goto(origin);
      await observer.locator('#activity[data-state="idle"]').waitFor({state:"attached"});
      assert.equal(await observer.locator("h1").getAttribute("data-state"),"unverified");
      let waiting;
      // Both boot paths check the media, languages and live scan. Exercise the
      // shared stream deadlines and subscriber limit once in standalone Rescue.
      if (!process.env.OPENLEPUS_UBOOT && kinds[0] === "blank") {
        // A silent stream exercises the heartbeat deadline even while TCP
        // remains open. Pause only this disposable guest, then resume it.
        vm.kill("SIGSTOP");
        try {
          await observer.locator('#activity[data-state="stale"]').waitFor({timeout:22000});
          assert(await observer.locator("#check").isDisabled());
        } finally {
          vm.kill("SIGCONT");
        }
        for (const view of [page, observer]) {
          await view.locator("#check:enabled").waitFor({timeout:10000});
        }
      } else if (!process.env.OPENLEPUS_UBOOT) {
        // The firmware reserves two streams. A third page can still load
        // and must receive current state once an observer disconnects.
        waiting = await browser.newPage();
        const busy = waiting.waitForResponse(r => r.url() === origin+"/events");
        await waiting.goto(origin);
        assert.equal((await busy).status(),503);
        await waiting.locator('#activity[data-state="stale"]').waitFor();
        assert(await waiting.locator("#check").isDisabled());
      }
      for (const view of [page, observer]) {
        await view.evaluate(() => { window.originalHeading = document.querySelector("h1"); });
      }
      assert.equal(await verifyMedia(dir+"/qmp",1),initial);
      const checked = page.waitForResponse(r => r.url() === origin+"/en/check");
      await page.locator("#check").click();
      assert.equal((await checked).status(),204);
      for (const view of [page, observer]) {
        await view.locator('h1[data-state="'+state+'"]').waitFor();
        assert(await view.evaluate(() => window.originalHeading === document.querySelector("h1")));
        assert.equal(await view.locator("#check").count(),0);
      }
      assert.equal(await observer.locator("h1").textContent(),zh);
      await observer.close();
      if (waiting) {
        const afterScan = await verifyMedia(dir+"/qmp",1);
        await waiting.locator('h1[data-state="'+state+'"]').waitFor({timeout:10000});
        assert.equal(await waiting.locator("#check").count(),0);
        assert.equal(await verifyMedia(dir+"/qmp",1),afterScan);
        await waiting.close();
      }
      assert.equal(page.url(),origin+"/en");
      assert.equal(await page.locator("h1").textContent(),en);
      const read = await verifyMedia(dir+"/qmp",1);
      t.diagnostic("Requested full check read " + (read-initial) + " bytes");
      assert(read - initial >= (kinds[0] === "blank" ? 145 : 72) * 1048576);
      await page.locator("#language").click();
      await page.waitForURL(origin+"/");
    }
    for (const [language, title, width] of [["zh-CN",zh,390],["en",en,1024]]) {
      await page.setViewportSize({width,height:768});
      if (language === "en") {
        await page.locator("#language").click();
        await page.waitForURL(origin+"/en");
      }
      await page.locator('#activity[data-state="idle"]').waitFor({state:"attached"});
      assert.equal(await page.locator("html").getAttribute("lang"),language);
      assert.equal(await page.locator("h1").textContent(),title);
      assert.equal(await page.locator("h1").getAttribute("data-state"),state);
      assert.equal(await page.locator("input,form,button").count(),0);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth && document.images[0].naturalWidth > 0));
      if (process.env.RESCUE_SCREENSHOTS && !kinds.length)
        await page.screenshot({path:buildPath(`rescue-${language}.png`)});
    }
    assert.deepEqual(external,[]);
    assert.equal((await page.request.post(origin+"/check")).status(),405);
    if (kinds[0] === "large") assert.equal(await verifyMedia(dir+"/qmp",1),initial);
    assert.equal((await page.request.post(origin+"/install")).status(),405);
    assert.equal((await page.request.get(origin+"/missing")).status(),404);
    assert.doesNotMatch(log,/Starting kernel|Linux version|panic|assertion/);
  });
}
