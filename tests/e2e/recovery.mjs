import assert from "node:assert/strict";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { connect } from "node:net";
import { chromium } from "playwright-core";
import { buildPath } from "./artifacts.mjs";
import { region as readRegion } from "./firmware-disk.mjs";
import { testLogLevel, traceSteps } from "./trace-steps.mjs";

// The uploader can be in the background while the other page watches the
// device. Capture the next XHR before clicking and wait for loadend directly.
// Chrome can evict large uploads from the inspector's response cache.
export async function watchUpload(page) {
  const capture = await page.evaluateHandle(() => {
    const send = XMLHttpRequest.prototype.send;
    let finished;
    XMLHttpRequest.prototype.send = function(body) {
      XMLHttpRequest.prototype.send = send;
      finished = new Promise(resolve => {
        this.addEventListener("loadend", () => {
          resolve({status:this.status, text:this.responseText});
        }, {once:true});
      });
      return send.call(this, body);
    };
    return () => {
      if (!finished) XMLHttpRequest.prototype.send = send;
      return finished;
    };
  });
  return async () => {
    let timer;
    try {
      const response = await Promise.race([
        capture.evaluate(finish => finish()),
        new Promise((_, reject) => {
          timer = setTimeout(() => reject(new Error("Rescue upload did not finish within 120 s")), 120000);
        }),
      ]);
      assert(response, "Rescue click did not start an upload");
      return response;
    } finally {
      clearTimeout(timer);
      await capture.dispose();
    }
  };
}

// Observe the device's own progress in the rendered view. An upload bar
// alone can reach 100% before any bytes reach the target slot.
export async function watchWrites(view, mark) {
  await view.evaluate(element => {
    window.deviceWrites = [];
    const observer = new MutationObserver(() => {
      const percent = /(\d+)%/.exec(element.textContent);
      if (percent) window.deviceWrites.push(Number(percent[1]));
    });
    observer.observe(element,{subtree:true,childList:true,characterData:true});
    window.stopWatchingWrites = () => {
      observer.disconnect();
      return window.deviceWrites;
    };
  });
  return async () => {
    // The upload response and the device feed travel independently. Keep
    // observing until the page renders the last quarter, even after HTTP 202.
    const page = view.page();
    mark("waiting-write", 75);
    try {
      await page.waitForFunction(() => window.deviceWrites.some(n => n >= 75), null, {polling:100,timeout:5000});
    } catch (error) {
      // A navigation may have removed the observer. Keep the original error.
      const steps = await page.evaluate(() => window.stopWatchingWrites()).catch(() => null);
      if (!steps) mark("write-unknown");
      else if (steps.length) mark("rendered-write", steps.at(-1), steps.length);
      else mark("no-rendered-write");
      throw error;
    }
    const steps = await page.evaluate(() => window.stopWatchingWrites());
    mark("rendered-write", steps.at(-1), steps.length);
    assert(steps.some(n => n > 0 && n < 100));
    assert(steps.every((n, i) => n <= 100 && n % 5 === 0 && (!i || steps[i - 1] <= n)));
  };
}

export async function retryInstall(port, image, slotA, hasReceipt) {
  const origin = "http://127.0.0.1:"+port;
  const code = (await readFile(buildPath("direct/provision/approval"),"utf8")).trim();
  const browser = await chromium.launch({channel:"chrome"});
  try {
    const page = await browser.newPage();
    await page.goto(origin+"/en");
    await page.locator("#check:enabled").click();
    await page.locator('h1[data-state="blank"]').waitFor();
    const observer = await browser.newPage();
    await observer.goto(origin);
    await observer.locator('h1[data-state="blank"]').waitFor();
    async function install() {
      await page.locator("#install:enabled").waitFor();
      await page.locator("#bundle").setInputFiles(buildPath("direct/factory.olup"));
      await page.getByText(/virt-a64 · factory/).waitFor();
      await page.locator("#approval").fill(code);
      await page.locator("#approve").check();
      const response = await watchUpload(page);
      await page.locator("#install").click();
      return response();
    }
    assert.deepEqual(await install(), {status:200, text:"received\nupdate_failed\n"});
    const receipt = await readRegion(image,11*512,512);
    if (hasReceipt) assert.equal(receipt.subarray(0,12).toString(),"OLRC-install");
    else assert(receipt.equals(Buffer.alloc(512)), "receipt changed");
    assert((await readRegion(image,0,512)).equals(Buffer.alloc(512)), "partition table changed");
    assert((await readRegion(image,8*512,3*512)).equals(Buffer.alloc(3*512)), "boot records changed");
    assert((await readRegion(image,slotA,128*1024)).equals(Buffer.alloc(128*1024)), "first block changed");
    async function checkFailure(view, title) {
      await view.locator('#activity[data-state="update_failed"]').waitFor();
      assert.equal(await view.locator("h1").getAttribute("data-state"),hasReceipt ? "incomplete" : "blank");
      assert.equal(await view.locator("h1").textContent(),title);
      assert(await view.locator("#write-progress").isHidden());
      await view.locator("#install:enabled").waitFor();
    }
    const title = hasReceipt ? "发现未完成的安装" : "空白系统盘";
    await checkFailure(page, hasReceipt ? "Incomplete installation" : "Blank system disk");
    await checkFailure(observer, title);
    await observer.reload();
    await checkFailure(observer, title);
    assert.deepEqual(await install(), {status:200, text:"received\nverified\ninstalled\n"});
  } finally {
    await browser.close();
  }
}

export async function recover(t, router, port, image, repair=false) {
  return traceSteps(t, "rescue", mark => runRecovery(t, router, port, image, repair, mark));
}

async function runRecovery(t, router, port, image, repair, mark) {
  mark(repair ? "repair" : "install");
  const code = (await readFile(buildPath("direct/provision/approval"),"utf8")).trim();
  const operation = repair ? "/repair" : "/install";
  const origin = "http://127.0.0.1:"+port;
  await router.expect(/lwIP listening/);
  mark("listening");
  const browser = await chromium.launch({channel:"chrome"});
  try {
    const page = await browser.newPage({viewport:{width:390,height:844}});
    let errors = 0;
    page.on("pageerror", () => {
      errors++;
      mark("page-error");
    });
    page.on("framenavigated", frame => {
      if (frame === page.mainFrame()) mark("document-commit");
    });
    page.on("response", response => {
      if (response.url() === origin + operation) mark("upload-http", response.status());
      if (response.request().isNavigationRequest()) mark("document-http", response.status());
    });
    page.on("requestfinished", request => {
      if (request.url() === origin + operation) mark("upload-finished");
      if (request.isNavigationRequest()) mark("document-finished");
    });
    page.on("requestfailed",request => {
      if (request.resourceType() === "eventsource") return;
      mark(request.isNavigationRequest() ? "document-failed" : request.method() === "POST" ? "upload-failed" : "asset-failed");
      switch (request.failure()?.errorText) {
        case "net::ERR_ABORTED": mark("aborted"); break;
        case "net::ERR_CONNECTION_CLOSED": mark("closed"); break;
        case "net::ERR_CONNECTION_RESET": mark("reset"); break;
        case "net::ERR_TIMED_OUT": mark("timeout"); break;
      }
    });
    let external = 0;
    await page.route("**/*",route => {
      if (new URL(route.request().url()).origin===origin) {
        if (route.request().isNavigationRequest()) mark("document-routed");
        return route.continue();
      }
      external++;
      return route.abort();
    });
    await page.goto(origin);
    await page.locator('#activity[data-state="idle"]').waitFor({state:"attached"});
    mark("idle");
    if (repair) await page.locator("#install:enabled").waitFor();
    // Keep one HTTP request incomplete while Chrome fetches three assets.
    const idle = connect(port,"127.0.0.1");
    idle.on("error",()=>{});
    await once(idle,"connect");
    try {
      idle.write("GET /");
      const assets = await page.evaluate(() =>
        Promise.all(["/mark.webp","/transfer.js","/recovery.wasm"].map(async path => {
          const response = await fetch(path);
          return response.ok && (await response.arrayBuffer()).byteLength > 0;
        })));
      assert.deepEqual(assets,[true,true,true]);
    } finally {
      idle.destroy();
    }
    if (!repair) {
      assert.equal(await page.locator("h1").getAttribute("data-state"),"unverified");
      assert.equal(await page.locator("#bundle").count(),0);
      await page.locator("#check").click();
      await page.locator('h1[data-state="blank"]').waitFor();
      assert.equal(page.url(),origin+"/");
    }
    assert.equal(await page.locator("h1").getAttribute("data-state"),repair?"damaged":"blank");
    await page.locator("#install:enabled").waitFor();
    assert(await page.evaluate(() => {
      const rect = selector => document.querySelector(selector).getBoundingClientRect();
      return rect("h1").left <= 16 && rect("#approval").left === rect("h1").left &&
        rect("#install").height >= 44 && rect("#approval").height >= 44;
    }), "The recovery form and heading must share a single phone gutter");
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    if (process.env.RESCUE_SCREENSHOTS) await page.screenshot({path:buildPath("recovery-mobile.png"),fullPage:true});
    assert.equal(await page.locator("#show-reset").count(),0);
    assert.equal((await page.request.post(origin+(repair?"/install":"/repair"))).status(),405);
    assert.equal((await page.request.post(origin+operation)).status(),403);
    const invalid = {name:"bad.olst",mimeType:"application/octet-stream",buffer:Buffer.alloc(2048)};
    await page.locator("#bundle").setInputFiles(invalid);
    await page.locator("#install").click();
    await page.getByText("请核对授权码和操作").waitFor();
    await page.locator("#approval").fill(code);
    await page.locator("#approve").check();
    await page.locator("#install").click();
    await page.getByText("机型、签名或镜像内容不正确").waitFor();
    await page.locator("#language").click();
    await page.waitForURL(origin+"/en");
    await page.setViewportSize({width:1024,height:768});
    await page.locator("#install:enabled").waitFor();
    const headers = {"X-OpenLepus-Confirm":code,"Content-Type":"application/octet-stream",Origin:origin};
    // Use only a synthetic wrong code in request diagnostics.
    const denied = await page.request.post(origin+operation,{
      headers:{...headers,"X-OpenLepus-Confirm":code==="0000000000000000"?"1111111111111111":"0000000000000000"},
      data:Buffer.alloc(2048),
    });
    assert.equal(denied.status(),403);
    const path = buildPath("direct", repair ? "test-2.olup" : "factory.olup");
    const bundle = await readFile(path);
    const block = 128*1024;
    const payload = 512 + Math.ceil(bundle.readUInt32LE(260)/512)*512 + bundle.readUInt32LE(264);
    const prefix = 768 + 32*Math.ceil(payload/block);
    const target = (repair ? 97 : 49)*1048576;
    const region = (pos,n) => readRegion(image,pos,n);
    const control = await region(4096,1024);
    const observer = await browser.newPage();
    // This page stays connected while the first page navigates. Count
    // events only. Do not retain the event bodies or change the feed.
    const tracing = testLogLevel() !== "off";
    let events = 0, lastEvent;
    if (tracing) {
      try {
        const session = await observer.context().newCDPSession(observer);
        await session.send("Network.enable");
        session.on("Network.eventSourceMessageReceived", () => {
          events++;
          lastEvent = performance.now();
        });
      } catch {
        mark("observer-no-trace");
      }
    }
    // A lost asset during startup must not strand a headless device. The
    // next status event retries the module while the form stays disabled.
    let transferLoads = 0;
    await observer.route(origin+"/recovery.wasm", async route => {
      transferLoads++;
      mark("module-load", transferLoads);
      if (transferLoads === 1) return route.abort();
      assert(await observer.locator("#install").isDisabled());
      await route.continue();
    });
    await observer.goto(origin);
    await observer.locator("#install:enabled").waitFor();
    assert.equal(transferLoads,2);
    await observer.unroute(origin+"/recovery.wasm");
    let uploads = 0;
    for (const view of [page, observer]) {
      view.on("request", request => {
        if (request.method() === "POST" && request.url() === origin + operation) uploads++;
      });
    }
    const draft = () => page.evaluate(() => [
      document.activeElement.id, scrollY, document.querySelector("#approval").value === "draft",
    ]);
    const partial = async (bytes,length=bundle.length,observe=false) => {
      mark(observe ? "interrupt-write" : "partial-open", bytes.length, length);
      const socket = connect(port,"127.0.0.1");
      socket.setTimeout(15000, () => {
        mark("partial-timeout", socket.bytesRead, socket.bytesWritten);
        socket.destroy(new Error("partial request timeout"));
      });
      await once(socket,"connect");
      mark("partial-connected");
      // A timeout can fire while the two pages observe the in-flight write.
      // Subscribe before sending and surface the same error at the close check.
      const closed = once(socket,"close");
      closed.catch(() => mark("partial-error"));
      const before = events;
      socket.write(["POST "+operation+" HTTP/1.1","Host: 127.0.0.1:"+port,
        ...Object.entries(headers).map(([k,v]) => k+": "+v),"Content-Length: "+length,"",""].join("\r\n"));
      socket.write(bytes, error => { if (!error) mark("partial-flushed", socket.bytesWritten); });
      if (observe) {
        // No browser initiated this upload. Both pages learn from the device
        // while the body and original HTTP response are still incomplete.
        try {
          await observer.locator('#activity[data-state="writing"]').waitFor({timeout:3000});
        } catch (error) {
          if (tracing) {
            // A local socket flush cannot establish that the first block
            // reached the disk. Sample once without retrying the upload.
            if (lastEvent === undefined) mark("observer-no-events");
            else mark("observer-events", events-before, Math.round(performance.now()-lastEvent));
            const writing = view => view.locator("#activity").getAttribute("data-state", {timeout:250})
              .then(state => Number(state === "writing"), () => null);
            const [matches, primary, secondary] = await Promise.all([
              region(target,block).then(data => Number(data.equals(bundle.subarray(prefix,prefix+block))), () => null),
              writing(page), writing(observer),
            ]);
            mark("partial-block", matches);
            mark("partial-writing", primary, secondary);
          }
          socket.destroy();
          throw error;
        }
        mark("observer-writing");
        // A reconnect must not wait for the uploader to send more data.
        await observer.reload({timeout:3000});
        mark("observer-reloaded");
        for (const view of [page, observer]) {
          await view.locator('#activity[data-state="writing"]').waitFor({timeout:3000});
          assert(await view.locator("#write-progress").isVisible());
          assert(await view.locator("#install").isDisabled());
          assert(await view.locator("#bundle").isDisabled());
        }
        const activity = await page.locator("#activity").textContent();
        assert.match(activity, /Writing system image · \d+%/);
        mark("partial-write", Number(/(\d+)%/.exec(activity)[1]));
        assert.match(await observer.locator("#activity").textContent(), /正在写入系统镜像 · \d+%/);
        assert.deepEqual(await draft(), ["language",24,true]);
        assert.equal((await observer.request.post(origin+operation)).status(),503);
        mark("busy-http", 503);
        assert(await page.locator("#install").isDisabled());
      }
      mark("partial-end");
      socket.end();
      socket.resume();
      await closed;
      mark("partial-closed", socket.bytesRead);
      assert.deepEqual(await region(4096,1024),control);
      mark("control-intact");
    };
    const first = Buffer.from(bundle.subarray(0,prefix+block+512));
    const untouched = await region(target,2*block);
    mark("corrupt-header");
    first[0] ^= 1;
    await partial(first);
    assert((await region(target,2*block)).equals(untouched));
    first[0] ^= 1;
    // The approval input is disabled while another client writes. Keep focus
    // on an available link and a local draft in the unchanged English page.
    await page.setViewportSize({width:1024,height:440});
    await page.locator("#approval").fill("draft");
    await page.locator("#language").focus();
    await page.evaluate(() => scrollTo(0,24));
    await partial(first,bundle.length,true);
    for (const view of [page, observer]) {
      await view.locator('#activity[data-state="interrupted"]').waitFor();
      assert(await view.locator("#write-progress").isHidden());
      await view.locator("#install:enabled").waitFor();
      if (!repair) await view.locator('h1[data-state="incomplete"]').waitFor();
    }
    assert.deepEqual(await draft(), ["language",24,true]);
    assert.equal(uploads,0,"An observer must only reconnect to the device feed");
    await page.setViewportSize({width:1024,height:768});
    // The first block is durable before EOF. Never publish the partial slot.
    assert((await region(target,block)).equals(bundle.subarray(prefix,prefix+block)));
    assert((await region(target+block,block)).equals(untouched.subarray(block)));
    mark("first-block-only");
    if (!repair) {
      // An interrupted first install is bound to the original signed manifest.
      const other = await readFile(buildPath("direct/test-2.olup"));
      mark("other-manifest");
      await partial(other.subarray(0,block+16384),other.length);
      assert((await region(target,block)).equals(bundle.subarray(prefix,prefix+block)));
    }
    const damaged = Buffer.from(bundle);
    mark("damaged-upload");
    damaged[prefix+block+42] ^= 1;
    await page.locator("#bundle").setInputFiles({name:"damaged.olup",mimeType:"application/octet-stream",buffer:damaged});
    await page.locator("#approval").fill(code);
    await page.locator("#approve").check();
    const rejection = await watchUpload(page);
    await page.locator("#install").click();
    // Progress can render the rejection before the response has ended.
    // Require both observations within the same original time budget.
    await Promise.all([
      rejection().then(response => {
        mark("damaged-end", response.status);
        assert.equal(response.status, 200);
        assert(response.text === "received\nupdate_invalid\n", "unexpected damaged image response");
      }),
      page.getByText("Invalid device model, signature or image.").waitFor({timeout:120000})
        .then(() => mark("damaged-message")),
    ]);
    assert.deepEqual(await region(4096,1024),control);
    assert((await region(target+block,block)).equals(untouched.subarray(block)));
    const prior = events;
    mark("reload", prior);
    try {
      await page.reload();
    } catch (error) {
      mark("reload-failed");
      if (tracing) {
        if (lastEvent !== undefined) mark("observer-events", events-prior, Math.round(performance.now()-lastEvent));
        else mark("observer-no-events");
        // A separate HTTP client checks one static asset after the failure.
        // Never reload twice or repeat the upload.
        try {
          const asset = await observer.request.get(origin+"/mark.webp", {timeout:1500, maxRedirects:0});
          mark("observer-asset", asset.status());
        } catch {
          mark("observer-unavailable");
        }
      }
      throw error;
    }
    mark("reloaded", events-prior);
    await page.locator("#install:enabled").waitFor();
    await page.locator("#bundle").setInputFiles(invalid);
    await page.locator("#approval").fill(code);
    await page.locator("#approve").check();
    await page.route("**"+operation,route=>route.abort(),{times:1});
    await page.locator("#install").click();
    await page.getByText("Connection lost. Check the system version.").waitFor();
    await page.locator("#approval").fill("");
    await page.locator("#bundle").setInputFiles(path);
    await page.getByText(repair ? /virt-a64 · test-2/ : /virt-a64 · factory/).waitFor();
    assert.equal(uploads,2,"The damaged image and the disconnected upload each ran once");
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    if (process.env.RESCUE_SCREENSHOTS) await page.screenshot({path:buildPath("recovery-desktop.png"),fullPage:true});
    await page.locator("#approval").fill(code);
    await page.locator("#approve").check();
    const upload = await watchUpload(page);
    const checkWrites = await watchWrites(observer.locator("#activity"), mark);
    mark("submit");
    await page.locator("#install").click();
    if (process.env.RESCUE_SCREENSHOTS) {
      const mode = repair ? "repair" : "install";
      await observer.waitForFunction(() => window.deviceWrites.some(n => n >= 25), null, {polling:100});
      await observer.screenshot({path:buildPath(`recovery-${mode}-live.png`), fullPage:true});
    }
    try {
      const response = await upload();
      mark("xhr-end", response.status);
      assert.equal(response.status, 200);
      assert.equal(response.text,"received\nverified\n"+(repair?"repaired":"installed")+"\n");
      await page.getByText(repair?/Repaired\./:/Installed\./).waitFor();
      await observer.locator('#activity[data-state="restarting"]').waitFor();
      mark("restarting");
    } catch (error) {
      const percent = await observer.evaluate(() => window.deviceWrites.at(-1)).catch(() => null);
      if (Number.isInteger(percent)) mark("rendered-write", percent);
      else mark("write-unknown");
      throw error;
    }
    await checkWrites();
    assert.equal(uploads,3,"Only the explicit retry may submit the new image");
    assert(await observer.locator("#install").isDisabled());
    assert.equal(await page.locator("#upload-progress").evaluate(p=>p.value),1);
    assert(await observer.locator("#write-progress").isHidden());
    assert.equal(external,0);
    assert.equal(errors,0);
    const pages = await router.expect(/Rescue upload pages bytes (\d+)/);
    assert.equal(Number(pages[1]),block);
    t.diagnostic("Rescue package "+bundle.length+" bytes "+operation);
    t.diagnostic(pages[0]);
    const heap = await router.expect(/Rescue peak heap (\d+)/);
    t.diagnostic(heap[0]);
    assert(Number(heap[1]) < 65536);
  } finally {
    mark("browser-close");
    await browser.close();
  }
}
