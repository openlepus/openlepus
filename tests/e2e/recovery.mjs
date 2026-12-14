import assert from "node:assert/strict";
import { once } from "node:events";
import { open, readFile } from "node:fs/promises";
import { connect } from "node:net";
import { chromium } from "playwright-core";

export async function recover(t, router, port, image, repair=false) {
  const code = (await readFile("_build/direct/provision/approval","utf8")).trim();
  const operation = repair ? "/repair" : "/install";
  const origin = "http://127.0.0.1:"+port;
  await router.expect(/lwIP listening/);
  const browser = await chromium.launch({channel:"chrome"});
  try {
    const page = await browser.newPage({viewport:{width:390,height:844}});
    const errors = [];
    page.on("pageerror",e => {
      errors.push(e.message);
      t.diagnostic("Recovery client error: "+e.message);
    });
    page.on("requestfailed",request => {
      if (request.method()==="GET") t.diagnostic("Failed asset "+new URL(request.url()).pathname);
    });
    const external = [];
    await page.route("**/*",route => {
      if (new URL(route.request().url()).origin===origin) return route.continue();
      external.push(route.request().url());
      return route.abort();
    });
    await page.goto(origin);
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
      await page.waitForURL(origin+"/check");
    }
    assert.equal(await page.locator("h1").getAttribute("data-state"),repair?"damaged":"blank");
    await page.locator("#install:enabled").waitFor();
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    if (process.env.RESCUE_SCREENSHOTS) await page.screenshot({path:"_build/recovery-mobile.png",fullPage:true});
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
    const path = "_build/direct/"+(repair?"test-2":"factory")+".olup";
    const bundle = await readFile(path);
    const block = 128*1024;
    const payload = 512 + Math.ceil(bundle.readUInt32LE(260)/512)*512 + bundle.readUInt32LE(264);
    const prefix = 768 + 32*Math.ceil(payload/block);
    const target = (repair ? 97 : 49)*1048576;
    const region = async (pos,n) => {
      const f = await open(image,"r");
      try {
        const data = Buffer.alloc(n);
        assert.equal((await f.read(data,0,n,pos)).bytesRead,n);
        return data;
      } finally { await f.close(); }
    };
    const control = await region(4096,1024);
    const partial = async (bytes,length=bundle.length) => {
      const socket = connect(port,"127.0.0.1");
      socket.setTimeout(15000,()=>socket.destroy(new Error("partial request timeout")));
      await once(socket,"connect");
      socket.write(["POST "+operation+" HTTP/1.1","Host: 127.0.0.1:"+port,
        ...Object.entries(headers).map(([k,v]) => k+": "+v),"Content-Length: "+length,"",""].join("\r\n"));
      socket.end(bytes);
      socket.resume();
      await once(socket,"close");
      assert.deepEqual(await region(4096,1024),control);
    };
    const first = Buffer.from(bundle.subarray(0,prefix+block+512));
    const untouched = await region(target,2*block);
    first[0] ^= 1;
    await partial(first);
    assert((await region(target,2*block)).equals(untouched));
    first[0] ^= 1;
    await partial(first);
    // The first block is durable before EOF. Never publish the partial slot.
    assert((await region(target,block)).equals(bundle.subarray(prefix,prefix+block)));
    assert((await region(target+block,block)).equals(untouched.subarray(block)));
    if (!repair) {
      // An interrupted first install is bound to the original signed manifest.
      const other = await readFile("_build/direct/test-2.olup");
      await partial(other.subarray(0,block+16384),other.length);
      assert((await region(target,block)).equals(bundle.subarray(prefix,prefix+block)));
    }
    const damaged = Buffer.from(bundle);
    damaged[prefix+block+42] ^= 1;
    await page.locator("#bundle").setInputFiles({name:"damaged.olup",mimeType:"application/octet-stream",buffer:damaged});
    await page.locator("#approval").fill(code);
    await page.locator("#approve").check();
    await page.locator("#install").click();
    await page.getByText("Invalid device model, signature or image.").waitFor({timeout:120000});
    assert.deepEqual(await region(4096,1024),control);
    assert((await region(target+block,block)).equals(untouched.subarray(block)));
    await page.reload();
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
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    if (process.env.RESCUE_SCREENSHOTS) await page.screenshot({path:"_build/recovery-desktop.png",fullPage:true});
    await page.locator("#approval").fill(code);
    await page.locator("#approve").check();
    // Chrome may evict an XHR from the inspector cache for a large upload.
    // Observe the actual response consumed by the page.
    await page.evaluate(() => {
      const send = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.send = function(body) {
        this.addEventListener("loadend",() => { window.result = this.responseText; });
        return send.call(this,body);
      };
    });
    await page.locator("#install").click();
    await page.waitForFunction(() => window.result !== undefined,null,{timeout:120000});
    const data = await page.evaluate(() => window.result);
    assert.equal(data,"received\nverified\n"+(repair?"repaired":"installed")+"\n");
    await page.getByText(repair?/Repaired\./:/Installed\./).waitFor();
    assert.equal(await page.locator("progress").evaluate(p=>p.value),1);
    assert.deepEqual(external,[]);
    assert.deepEqual(errors,[]);
    const pages = await router.expect(/Rescue upload pages bytes (\d+)/);
    assert.equal(Number(pages[1]),block);
    t.diagnostic("Rescue package "+bundle.length+" bytes "+operation);
    t.diagnostic(pages[0]);
    const heap = await router.expect(/Rescue peak heap (\d+)/);
    t.diagnostic(heap[0]);
    assert(Number(heap[1]) < 65536);
  } finally {
    await browser.close();
  }
}
