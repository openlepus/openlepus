import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { loopbackPort } from "./loopback.mjs";
import { checkRescueAssets } from "./rescue-assets.mjs";
import { disk, verifyMedia } from "./rescue-media.mjs";
import { setTimeout as delay } from "node:timers/promises";
import { chromium } from "playwright-core";
import { buildPath } from "./artifacts.mjs";

const efi = process.env.OPENLEPUS_RESCUE_FIRMWARE || process.env.OPENLEPUS_EFI;
assert(efi, "Set OPENLEPUS_RESCUE_FIRMWARE to external ARM64 UEFI firmware");
assert(!process.env.OPENLEPUS_DIRECT_EFI || efi, "Direct EFI needs its external EFI firmware");

const cases = [
  [[], "missing"], [["read-failure"], "unreadable"],
  [["blank"], "blank"], [["damaged"], "damaged"], [["recognized"], "recognized"],
  [["large"], "unsupported"], [["middle"],"unsupported"],
  [["small"], "unsupported"], [["tail"], "unsupported"], [["old"], "unsupported"],
  [["blank","blank"], "multiple"],
];

if (process.env.OPENLEPUS_RESCUE_DEDICATED === "1") {
  cases.push([["incomplete"], "incomplete"]);
  test("writable EFI Rescue rejects two distinct dedicated adapters", {timeout:30000}, async t => {
    const vm = spawn("qemu-system-aarch64", [
      "-machine","virt,acpi=off","-cpu","cortex-a57","-accel","tcg","-m","512",
      "-nodefaults","-display","none","-serial","stdio","-monitor","none","-no-reboot",
      "-bios",efi,"-kernel",process.env.OPENLEPUS_DIRECT_EFI || buildPath("recovery.efi"),
      "-device","virtio-rng-device",
      "-netdev","user,id=first,restrict=on","-device","virtio-net-device,netdev=first,mac=52:54:00:00:03:01",
      "-netdev","user,id=second,restrict=on","-device","virtio-net-device,netdev=second,mac=52:54:00:00:03:01",
    ], {stdio:["ignore","pipe","inherit"]});
    const closed = once(vm,"close");
    t.after(async () => {
      if (vm.exitCode === null) vm.kill("SIGKILL");
      await closed;
    });
    let log = "";
    vm.stdout.on("data", chunk => { log += chunk; });
    await closed;
    assert.match(log,/SNP adapter selection failed/);
    assert.doesNotMatch(log,/SNP initialized|lwIP listening|Linux version/);
  });
}

for (const [kinds, state] of cases) {
  test("standalone EFI Rescue with "+(kinds.join("+") || "no disk"), { timeout: 60000 }, async t => {
    const dir = await mkdtemp("/tmp/openlepus-rescue-");
    const port = await loopbackPort();
    const args = ["-machine","virt,acpi=off","-cpu","cortex-a57","-accel","tcg","-m","512",
      "-nodefaults","-display","none","-serial","stdio","-monitor","none","-no-reboot",
      "-bios",efi,"-qmp","unix:"+dir+"/qmp,server=on,wait=off",
      "-netdev","user,id=lan,restrict=on,hostfwd=tcp:127.0.0.1:"+port+"-10.0.2.15:80",
      "-device","virtio-rng-device","-device",
      "virtio-net-device,netdev=lan" + (process.env.OPENLEPUS_RESCUE_DEDICATED === "1" ? ",mac=52:54:00:00:03:01" : "")];
    // EDK II loads the application from QEMU's firmware configuration channel.
    // No ESP or other recovery disk can disguise a missing system disk.
    args.push("-kernel",process.env.OPENLEPUS_DIRECT_EFI || buildPath("rescue.efi"));
    for (const [i, kind] of kinds.entries()) {
      const path = dir+"/"+i+".img";
      await disk(path,kind);
      const medium = kind === "read-failure"
        ? "file.driver=blkdebug,file.image.driver=file,file.image.filename=" + path +
          ",file.inject-error.0.event=read_aio,file.inject-error.0.iotype=read" +
          ",file.inject-error.0.errno=5,file.inject-error.0.sector=10"
        : "file=" + path;
      args.push("-drive","if=none,id=d"+i+","+medium+",format=raw,readonly=on",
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
    assert.match(log,/lwIP listening/);
    const initial = await verifyMedia(dir+"/qmp",kinds.length);
    t.diagnostic("Boot read " + initial + " bytes including firmware probes");
    assert(initial < 1024 * 1024);
    browser = await chromium.launch({channel:"chrome"});
    const page = await browser.newPage({viewport:{width:390,height:844}});
    const origin = "http://127.0.0.1:"+port;
    const traces = new Map();
    const started = performance.now();
    function observe(view, label) {
      const events = [];
      traces.set(view, {label, events});
      const record = (kind, value) => {
        if (events.length === 16) events.shift();
        events.push({ms:Math.round(performance.now() - started), kind, value});
      };
      view.on("response", response => {
        if (new URL(response.url()).pathname === "/events") record("events", response.status());
      });
      view.on("requestfailed", request => {
        if (new URL(request.url()).pathname === "/events") record("failed", request.failure()?.errorText);
      });
      view.on("pageerror", error => record("pageerror", error.name));
    }
    observe(page, "page");
    if (kinds.length === 0) {
      await checkRescueAssets(origin, process.env.OPENLEPUS_RESCUE_DEDICATED === "1");
    }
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
      const beforeScan = await page.locator("h1").textContent();
      const observer = await browser.newPage();
      observe(observer, "observer");
      await observer.goto(origin);
      await observer.locator('#activity[data-state="idle"]').waitFor({state:"attached"});
      assert.equal(await observer.locator("h1").getAttribute("data-state"),"unverified");
      let waiting;
      // Both boot paths check the media, languages and live scan. Exercise the
      // shared stream deadlines and subscriber limit once in standalone Rescue.
      if (kinds[0] === "blank") {
        // A silent stream exercises the heartbeat deadline even while TCP
        // remains open. Pause only this disposable guest, then resume it.
        vm.kill("SIGSTOP");
        try {
          await observer.locator('#activity[data-state="stale"]').waitFor({timeout:22000});
          assert(await observer.locator("#check").isDisabled());
        } finally {
          vm.kill("SIGCONT");
        }
        const views = [page, observer];
        try {
          await Promise.all(views.map(view =>
            view.locator("#check:enabled").waitFor({timeout:10000})));
        } catch (error) {
          const states = await Promise.allSettled(views.map(view => view.evaluate(() => ({
            path:location.pathname,
            state:document.querySelector("#activity")?.dataset.state,
            media:document.querySelector("h1")?.dataset.state,
            disabled:document.querySelector("#check")?.disabled,
            visibility:document.visibilityState,
          }))));
          for (let i = 0; i < views.length; i++) {
            const state = states[i];
            t.diagnostic("Rescue resume " + JSON.stringify({
              ...traces.get(views[i]),
              state:state.status === "fulfilled" ? state.value : "unavailable",
            }));
          }
          throw error;
        }
      } else {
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
      const observed = await observer.locator("h1").textContent();
      const scanned = await page.locator("h1").textContent();
      assert(observed.trim() && scanned.trim());
      assert.notEqual(scanned, beforeScan);
      assert.notEqual(scanned, observed);
      await observer.close();
      if (waiting) {
        const afterScan = await verifyMedia(dir+"/qmp",1);
        await waiting.locator('h1[data-state="'+state+'"]').waitFor({timeout:10000});
        assert.equal(await waiting.locator("#check").count(),0);
        assert.equal(await verifyMedia(dir+"/qmp",1),afterScan);
        await waiting.close();
      }
      assert.equal(page.url(),origin+"/en");
      const read = await verifyMedia(dir+"/qmp",1);
      t.diagnostic("Requested full check read " + (read-initial) + " bytes");
      assert(read - initial >= (kinds[0] === "blank" ? 145 : 72) * 1048576);
      await page.locator("#language").click();
      await page.waitForURL(origin+"/");
      // The new subscriber must see the same result after the scan,
      // even when all stream slots had previously been occupied.
      await page.locator('#activity[data-state="idle"]').waitFor({state:"attached"});
      assert.equal(await page.locator("h1").textContent(),observed);
    }
    const dedicated = process.env.OPENLEPUS_RESCUE_DEDICATED === "1";
    const install = dedicated && ["blank", "incomplete"].includes(state);
    const repair = dedicated && ["recognized", "damaged"].includes(state);
    async function checkProjection() {
      await page.locator('#activity[data-state="idle"]').waitFor({state:"attached"});
      for (const fact of ["uefi", "snp"]) {
        assert.equal(await page.locator('dd[data-state="'+fact+'"]').count(), 1);
      }
      assert.equal(await page.locator("h1").getAttribute("data-state"),state);
      assert.equal((await page.locator("input,form,button").count()) > 0, install || repair);
    }
    async function checkLayout(width) {
      await page.setViewportSize({width,height:768});
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth && document.images[0].naturalWidth > 0));
    }
    await checkProjection();
    await checkLayout(390);
    // Page tests cover the full operation matrix in each locale.
    if (!kinds.length) {
      assert.equal(await page.locator("html").getAttribute("lang"),"zh-CN");
      assert.equal(await page.locator("h1").textContent(),"未检测到系统盘");
      if (process.env.RESCUE_SCREENSHOTS)
        await page.screenshot({path:buildPath("rescue-zh-CN.png")});
      await page.locator("#language").click();
      await page.waitForURL(origin+"/en");
      await checkProjection();
      assert.equal(await page.locator("html").getAttribute("lang"),"en");
      assert.equal(await page.locator("h1").textContent(),"No system disk detected");
    }
    await checkLayout(1024);
    if (process.env.RESCUE_SCREENSHOTS && !kinds.length)
      await page.screenshot({path:buildPath("rescue-en.png")});
    assert.deepEqual(external,[]);
    assert.equal((await page.request.post(origin+"/check")).status(),405);
    if (kinds[0] === "large") assert.equal(await verifyMedia(dir+"/qmp",1),initial);
    assert.equal((await page.request.post(origin+"/install")).status(),install ? 403 : 405);
    assert.equal((await page.request.post(origin+"/repair")).status(),repair ? 403 : 405);
    if (install || repair) {
      // A short body reaches the size check only with an exact target and
      // matching HTTP origin. No real credential or upload buffer is needed.
      const target = origin + (install ? "/install" : "/repair");
      for (const [url, source, status] of [
        [target, origin, 413],
        [target, origin + "/", 403],
        [target, origin.replace("http:", "https:"), 403],
        [target + "?probe=1", origin, 405],
      ]) {
        const response = await page.request.post(url, {
          headers:{Origin:source, "X-OpenLepus-Confirm":"0000000000000000", "Content-Type":"application/octet-stream"},
          data:Buffer.alloc(1),
        });
        assert.equal(response.status(), status);
      }
    }
    assert.equal((await page.request.get(origin+"/missing")).status(),404);
    assert.doesNotMatch(log,/Starting kernel|Linux version|panic|assertion/);
  });
}
