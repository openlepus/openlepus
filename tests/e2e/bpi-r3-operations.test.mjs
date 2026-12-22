import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";
import { tfBuild } from "./device-archive.mjs";
import { readNewc } from "./image-busybox-audit.mjs";
import { wiredIdentity } from "./bpi-r3-trace.mjs";
import { chromium } from "playwright-core";
import { bootR3, checkUpdateRefusal, guestCertificate } from "./bpi-r3.mjs";
import { loopbackPort } from "./loopback.mjs";
import { observeDashboard } from "./observations.mjs";
import { networkOnReload } from "./router-lab.mjs";

async function post(page, path, body) {
  return page.evaluate(async ({path, body}) => {
    const result = await fetch("/api/v1/"+path, {
      method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(body),
    });
    return result.status;
  }, {path,body});
}

for (const locale of ["en-US","zh-CN"]) {
  test("TF restart and reset retain the wired identity in "+locale, {timeout:240000}, async t => {
    assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
    const dir = await mkdtemp("/tmp/openlepus-ops-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    const port = await loopbackPort();
    const router = await bootR3(t, dir, {port, allowReboot:true});
    const [, id, fingerprint] = router.identity;
    const cert = await guestCertificate(port, router.identity);
    const pin = createHash("sha256").update(cert.publicKey.export({type:"spki",format:"der"})).digest("base64");
    const browser = await chromium.launch({channel:"chrome", args:["--ignore-certificate-errors-spki-list="+pin]});
    t.after(() => browser.close());
    const page = await browser.newPage({locale,viewport:{width:390,height:844}});
    page.on("pageerror", e => t.diagnostic(e.message));
    await observeDashboard(page);
    await page.goto("https://127.0.0.1:"+port);
    const before = await networkOnReload(page);
    assert.equal(before.boot_session.length,36);
    assert.equal(before.slot ?? null, null);
    assert.equal(before.release ?? null, null);
    const label = tfBuild(readNewc(await readFile(buildPath("device-tf-local/boot.cpio"))));
    const title = (locale === "zh-CN" ? "构建版本 " : "Build ") + label;
    assert.equal(before.tf_build, label);
    await page.locator("#release").filter({hasText:title}).waitFor({state:"attached"});
    await checkUpdateRefusal(page);
    assert.equal(await post(page,"reset","RESET"),422);
    assert.equal(await page.locator("#install,#bundle").count(),0);
    const original = before.settings.last;
    const octets = original.split(".").map(Number);
    octets[3]--;
    const changed = octets.join(".");
    await page.locator("#wired-toggle").click();
    await page.locator("#set-last").fill(changed);
    await page.locator("#apply:enabled").click();
    await page.locator("#confirm:enabled").waitFor();
    assert.equal(await post(page,"restart",{restart:before.boot_session}),409);
    assert.equal(await post(page,"reset",{reset:"RESET",boot:before.boot_session}),409);
    await page.locator("#confirm:enabled").click();
    await page.locator("#apply:enabled").waitFor();
    const writes = [];
    page.on("request", r => {
      if (/\/api\/v1\/(restart|reset)$/.test(r.url())) writes.push(r.postDataJSON());
    });
    for (const action of ["restart","reset"]) {
      const net = await networkOnReload(page);
      await page.locator("#diagnostics summary").first().click();
      await page.locator("#release").filter({hasText:title}).waitFor();
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      await page.locator("#open-system").click();
      await page.locator("#show-"+action+":enabled").click();
      if (action==="reset") await page.locator("#reset-text").fill("RESET");
      const count = writes.length;
      await page.locator("#do-"+action).click();
      const [, nextId, nextPin] = await router.expect(wiredIdentity,90000);
      assert(nextId === id && nextPin === fingerprint, "wired identity changed");
      if (action==="reset") await router.expect(/factory reset complete/,90000);
      await router.expect(/routing ready wan=wan lan=lan0/,90000);
      await page.locator("#restart-result[data-state=observed]").waitFor({timeout:60000});
      const active = await guestCertificate(port, router.identity);
      assert(active.raw.equals(cert.raw), "wired TLS certificate changed");
      assert.equal(writes.length,count+1);
      const current = await networkOnReload(page);
      assert.notEqual(current.boot_session,net.boot_session);
      assert.equal(current.tf_build, label);
      await page.locator("#release").filter({hasText:title}).waitFor({state:"attached"});
      assert.equal(current.settings.last,action==="restart" ? changed : original);
      assert.equal(await post(page,"restart",{restart:net.boot_session}),409);
      assert.equal(await post(page,"reset",{reset:"RESET",boot:net.boot_session}),409);
      router.mark("verified "+action);
    }
  });
}
