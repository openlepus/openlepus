import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { deviceData } from "./firmware-disk.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, adminIdentity, boot, efiFirmware, networkOnReload } from "./router-lab.mjs";
import { setupCard } from "./setup-card.mjs";

assert(efiFirmware, "Use an installed EFI guest for first setup");

async function tryRestart(page, restart) {
  return page.evaluate(async restart => {
    const result = await fetch("/api/v1/restart", {
      method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify({restart}),
    });
    return [result.status, result.headers.get("X-OpenLepus-Code")];
  }, restart);
}

// No upstream guest. The only browser route is a restricted loopback relay
// on a LAN client that must get the new gateway from DHCP after each move.
for (const locale of ["en-US", "zh-CN"]) {
  test("offline first setup, interruption and factory reset in " + locale, {timeout:300000}, async t => {
    const dir = await mkdtemp("/tmp/openlepus-setup-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    const card = setupCard(adminIdentity);
    const original = new URL(card.lan).hostname;
    const next = "172.22.9.1";
    const en = locale === "en-US";
    const language = en ? "en" : "zh-CN";
    const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]]);
    await router.expect(/routing ready/);
    const image = dir + "/state.img";
    const identity = await deviceData(image);
    const port = await loopbackPort();
    const client = boot(t, dir, "client", [["lan","02:02"]], port);
    async function connected(address) {
      const lease = await client.expect(/^lease=\S+ mask=\S+ gateway=(\S+) dns=\S+$/, 90000);
      assert.equal(lease[1], address);
      await client.expect(/^relay ready$/);
    }
    await connected(original);

    async function start(preference = locale, lang = language) {
      const page = await admin(t, port, {card, locale:preference, viewport:{width:390,height:844}});
      await page.locator("#setup[data-state=ready]").waitFor();
      assert.equal(await page.locator("html").getAttribute("lang"), lang);
      assert.equal(await page.locator("#setup h2").textContent(), lang === "en" ? "Set up this router" : "首次设置");
      assert.equal(await page.locator("#setup-address").textContent(), "https://" + original + "/");
      return page;
    }
    if (en) await (await start("fr-FR", "zh-CN")).close();

    async function move(page) {
      await page.locator("#setup-edit").click();
      const lan = page.locator("#set-lan");
      await lan.fill(await page.locator("#set-first").inputValue());
      await page.locator("#apply").click();
      await page.locator("#result").filter({hasText:en ? /DHCP pool/ : /地址池/}).waitFor();
      assert(await page.locator("#setup-reconnect").isHidden());
      await lan.fill(next);
      await page.locator("#set-first").fill("172.22.9.100");
      await page.locator("#set-last").fill("172.22.9.110");
      const reply = page.waitForResponse(r => r.url().endsWith("/config"));
      await page.locator("#apply").click();
      assert.equal((await reply).status(), 202);
      await router.expect(/settings pending/);
      await connected(next);
      await page.locator("#setup[data-state=review]").waitFor();
      await page.locator("#setup-edit:enabled").click();
      for (const [field,address] of [["next",next],["fallback",original]]) {
        const url = page.locator("#setup-" + field);
        assert.equal(await url.textContent(), "https://" + address + "/");
        assert.equal(await url.getAttribute("href"), null);
      }
      assert.equal(await page.locator("#confirm").textContent(), en ? "Confirm and save" : "确认保存");
    }

    const interrupted = await start();
    await move(interrupted);
    const before = await networkOnReload(interrupted);
    assert(before.deadline > 0 && before.trial_id);
    assert(await interrupted.locator("#show-restart").isDisabled());
    assert.deepEqual(await tryRestart(interrupted, before.boot_session), [409,"check_trial"]);
    const documentStart = await interrupted.evaluate(() => performance.timeOrigin);
    await interrupted.locator("#language").click();
    assert.equal(await interrupted.evaluate(() => performance.timeOrigin), documentStart);
    assert.equal(await interrupted.locator("#confirm").textContent(), en ? "确认保存" : "Confirm and save");
    await interrupted.locator(en ? "html[lang=zh-CN]" : "html[lang=en]").waitFor();
    const after = await networkOnReload(interrupted);
    assert.equal(after.trial_id, before.trial_id);
    assert.equal(after.deadline, before.deadline);
    assert.equal(after.settings.lan, next);
    await interrupted.close();
    await router.expect(/settings restored/, 65000);
    await connected(original);
    t.diagnostic("interrupted trial restored the original LAN");

    async function finish() {
      const page = await start();
      await move(page);
      await page.locator("#confirm:enabled").click();
      await router.expect(/settings committed/);
      await page.locator("#setup").waitFor({state:"hidden"});
      const saved = await networkOnReload(page);
      assert.equal(saved.settings.lan, next);
      assert.equal(saved.deadline, 0);
      assert(await page.locator("#setup").isHidden());
      return page;
    }
    const configured = await finish();
    const observer = await admin(t, port, {card, locale:en ? "zh-CN" : "en-US"});
    await observer.locator("#show-restart:enabled").waitFor({state:"attached"});
    await configured.locator("#diagnostics summary").click();
    await configured.locator("#age-gateway_ping[data-state=fresh]").waitFor();
    const gateway = await configured.locator("#check-gateway_ping").textContent();
    assert.match(gateway, en ? /No gateway reply|Gateway unknown/ : /网关无响应|网关状态未知/);
    if (gateway === (en ? "No gateway reply" : "网关无响应")) {
      assert.match(await configured.locator("#diagnostic-alert").textContent(), /WAN/);
    }
    assert.match(await configured.locator("#diagnostics").innerText(), /Web Rescue/);
    assert.deepEqual(await tryRestart(configured, ""), [422,"restart_invalid"]);
    const requests = [];
    for (const view of [configured, observer]) view.on("request", r => {
      if (r.url().endsWith("/restart")) requests.push(r.postDataJSON());
    });
    await configured.locator("#open-system").click();
    await configured.locator("#show-restart:enabled").click();
    await configured.locator("#do-restart").click();
    await configured.locator("#restart-result[data-state=observed]").waitFor({timeout:150000});
    assert.match(await configured.locator("#restart-result").textContent(),
      en ? /Device restarted/ : /设备已重新启动/);
    await observer.locator("#restart-result[data-state=new-boot]").waitFor({timeout:150000});
    assert.match(await observer.locator("#restart-result").textContent(),
      en ? /检测到新的系统启动/ : /New boot detected/);
    assert.deepEqual(requests, [{restart:before.boot_session}]);
    await observer.close();
    assert(await configured.locator("#diagnostics[open]").isVisible());
    assert.equal(await configured.locator("#set-lan").inputValue(), next);
    assert.deepEqual(await tryRestart(configured, before.boot_session), [409,"check_trial"]);
    t.diagnostic("both dashboards observed a new boot and the confirmed LAN, with one restart request");
    await configured.locator("#show-reset").click();
    await configured.locator("#reset-text").fill("RESET");
    await configured.locator("#do-reset").click();
    await router.expect(/factory reset complete/, 150000);
    await configured.close();
    await router.expect(/routing ready/);
    await connected(original);
    assert(await deviceData(image) === identity, "reset changed device identity");
    t.diagnostic("factory reset retained the device and restored the original LAN");
    await (await finish()).close();
  });
}
