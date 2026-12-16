import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { chromium } from "playwright-core";
import { dashboard } from "./interface-fixture.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot, localizedError, networkOnReload, secondAdmin, servicesProfile, wiredServices } from "./router-lab.mjs";

const pool = {offered:1, bound:4, declined:2, held:1, available:43, total:51};
const peer = {mac:"02:00:00:00:00:ab", address:"10.42.0.120"};

// Record the real client requests while controlling exactly when a trial
// becomes visible and how it ends.
async function wiredRequests(page) {
  const posts = [];
  await page.route("**/api/v1/{config,confirm}", route => {
    const req = route.request();
    posts.push([new URL(req.url()).pathname, req.postDataJSON()]);
    return route.fulfill({status:202, headers:{"X-OpenLepus-Code":"switching"}, body:"OK"});
  });
  const submit = async (button, path) => {
    await Promise.all([page.waitForResponse("**/api/v1/" + path), button.click()]);
  };
  return {posts, submit};
}

test("DHCP reservations use the wired trial, preserve drafts and distinguish missing evidence", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN", "en"]) await t.test(lang, async t => {
    const {page, network, push, interrupt, resume, refresh} = await dashboard(t, browser, lang);
    const en = lang === "en";
    const add = page.locator("#add-reservation");
    const mac = page.locator("#reservation-mac-0");
    const ip = page.locator("#reservation-ip-0");
    const apply = page.locator("#apply");
    const result = page.locator("#result");
    const list = page.locator("#reservation-list");
    const storage = page.locator("#lease-storage");
    const summary = page.locator("#dhcp-pool");
    const validation = async (zh, english) => {
      // The existing fixture rejects unexpected requests.
      await apply.click();
      assert.equal(await result.textContent(), en ? english : zh);
    };
    await page.locator("#wired-toggle").click();
    assert(await page.locator("#dhcp-status").isHidden());
    assert(await add.isHidden());
    Object.assign(network.settings, {wan_mode:"Static", wan_prefix:24, lan_prefix:24, resolver:"192.0.2.1"});
    for (const [state, zh, english] of [
      ["Loading","正在读取已保存的租约","Loading saved leases…"],
      ["ReadOnly","租约存储为只读","Lease storage is read-only."],
      ["Invalid","已保存的租约无效","Saved lease data is invalid."],
      ["Failed","租约存储故障","Lease storage failed."],
    ]) {
      network.dhcp = {storage:state};
      push();
      await storage.filter({hasText:en ? english : zh}).waitFor();
      assert.equal(await summary.textContent(), en ? "DHCP pool usage unknown" : "地址池用量未知");
      assert(await add.isDisabled());
      assert(await apply.isEnabled());
    }
    network.dhcp = {storage:"Ready", pool};
    push();
    await storage.filter({hasText:en ? "Lease storage ready" : "租约存储正常"}).waitFor();
    assert.match(await summary.textContent(), en ? /43 of 51 available.*Leased 4.*Offered 1.*Declined 2.*Held 1/ :
      /可用 43 \/ 51.*已租用 4.*待确认 1.*冲突 2.*暂留 1/);
    await page.locator("#pool-conflict").filter({hasText:en ? /temporarily blocked/ : /地址冲突/}).waitFor();
    await add.click();
    assert(await mac.evaluate(el => el === document.activeElement));
    for (const [input, label] of [[mac,en ? "MAC address" : "MAC 地址"],[ip,en ? "Reserved IP address" : "预留 IP 地址"]]) {
      assert((await input.getAttribute("aria-label")).startsWith(label));
      assert.equal(await input.getAttribute("dir"), "ltr");
    }
    for (const width of [320,390,800,1280]) {
      await page.setViewportSize({width,height:844});
      for (const colorScheme of ["dark","light"]) {
        await page.emulateMedia({colorScheme});
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
        assert((await add.boundingBox()).height >= 44);
        assert((await mac.boundingBox()).height >= 44);
      }
    }
    await page.setViewportSize({width:320,height:844});
    await mac.fill("ff:ff:ff:ff:ff:ff");
    await ip.fill(peer.address);
    await validation("请输入有效的设备 MAC 地址和地址池内的 IP 地址。",
      "Enter a valid device MAC address and an IP address in the DHCP pool.");
    await mac.fill(peer.mac.toUpperCase());
    await ip.fill("10.42.0.99");
    await validation("请输入有效的设备 MAC 地址和地址池内的 IP 地址。",
      "Enter a valid device MAC address and an IP address in the DHCP pool.");
    await ip.fill(peer.address);
    await add.click();
    await page.locator("#reservation-mac-1").fill(peer.mac);
    await page.locator("#reservation-ip-1").fill("10.42.0.121");
    await validation("每条预留的 MAC 地址和 IP 地址都必须唯一。",
      "Use a different MAC address and IP address for each reservation.");
    await page.locator("#reservation-mac-1").fill("02:00:00:00:00:ac");
    await page.locator("#reservation-ip-1").fill(peer.address);
    await validation("每条预留的 MAC 地址和 IP 地址都必须唯一。",
      "Use a different MAC address and IP address for each reservation.");
    await page.getByRole("button", {name:en ? "Remove, reservation 2" : "删除，第 2 条地址预留"}).click();
    assert.equal(await mac.inputValue(), peer.mac.toUpperCase());
    await mac.focus();
    await mac.evaluate(el => el.setSelectionRange(3, 8));
    network.dhcp.pool = {...pool, available:0, declined:0, bound:49};
    network.leases = [{...peer, mac:"02:00:00:00:00:ac", name:"old", expires:"200"}];
    push();
    await page.locator("#pool-empty").filter({hasText:en ? /No free/ : /已无可用/}).waitFor();
    assert(await page.locator("#pool-conflict").isHidden());
    assert.deepEqual(await mac.evaluate(el => [el === document.activeElement, el.selectionStart, el.selectionEnd]), [true,3,8]);
    assert.equal(await ip.inputValue(), peer.address);
    network.controller = "Stale";
    push();
    await page.locator("#add-reservation:disabled").waitFor();
    assert(await page.locator("#remove-reservation-0").isDisabled());
    assert(await apply.isDisabled());
    assert(!(await mac.isEditable()));
    assert.equal(await storage.textContent(), en ? "Lease storage status unknown" : "无法确认租约存储状态");
    assert.equal(await summary.textContent(), en ? "DHCP pool usage unknown" : "地址池用量未知");
    assert(await page.locator("#pool-empty").isHidden());
    network.controller = "Current";
    push();
    await refresh;
    assert(await add.isDisabled());
    resume();
    await page.locator("#add-reservation:enabled").waitFor();
    assert.deepEqual(await mac.evaluate(el => [el === document.activeElement, el.selectionStart, el.selectionEnd]), [true,3,8]);
    await validation("管理地址或预留地址已被其他设备占用", "Another device is using the management or reserved address.");
    network.leases[0].mac = peer.mac;
    network.dhcp.storage = "ReadOnly";
    push();
    await page.locator("#add-reservation:disabled").waitFor();
    assert(!(await mac.isEditable()));
    await validation("当前无法更改 DHCP 地址预留。", "DHCP reservations cannot be changed right now.");
    network.dhcp.storage = "Ready";
    push();
    await page.locator("#add-reservation:enabled").waitFor();
    await ip.focus();
    await ip.evaluate(el => el.setSelectionRange(2, 5));
    interrupt();
    await page.locator("#add-reservation:disabled").waitFor();
    assert.equal(await storage.getAttribute("data-state"), "unknown");
    assert.deepEqual(await ip.evaluate(el => [el === document.activeElement, el.selectionStart, el.selectionEnd]), [true,2,5]);
    resume();
    await page.locator("#add-reservation:enabled").waitFor();
    assert.equal(await storage.getAttribute("data-state"), "ready");
    assert.deepEqual(await ip.evaluate(el => [el === document.activeElement, el.selectionStart, el.selectionEnd]), [true,2,5]);
    assert.equal(await ip.inputValue(), peer.address);

    // Accept only the observed trial. No reservation-only endpoint or retry.
    const {posts, submit} = await wiredRequests(page);
    await submit(apply, "config");
    const plan = {...network.settings, reservations:[peer]};
    assert.deepEqual(posts, [["/api/v1/config",plan]]);
    Object.assign(network, {settings:plan, deadline:130, trial_id:"observed-trial"});
    push();
    const confirm = page.locator("#confirm:enabled");
    await confirm.waitFor();
    assert(await add.isDisabled());
    assert(!(await ip.isEditable()));
    await submit(confirm, "confirm");
    assert.deepEqual(posts[1], ["/api/v1/confirm", {deadline:130,trial_id:"observed-trial"}]);
    network.deadline = 0;
    delete network.trial_id;
    push();
    await result.filter({hasText:en ? "Settings saved." : "设置已保存"}).waitFor();
    await ip.fill("10.42.0.122");
    await submit(apply, "config");
    assert.deepEqual(posts[2][1].reservations, [{...peer, address:"10.42.0.122"}]);
    Object.assign(network, {settings:posts[2][1], deadline:132, trial_id:"second-trial"});
    push();
    await confirm.waitFor();
    Object.assign(network, {settings:plan, deadline:0});
    delete network.trial_id;
    push();
    await result.filter({hasText:en ? "Previous settings restored." : "已恢复原设置"}).waitFor();
    assert.equal(await ip.inputValue(), peer.address);
    await page.locator("#remove-reservation-0").click();
    await submit(apply, "config");
    const {reservations, ...without} = plan;
    assert.deepEqual(posts[3], ["/api/v1/config", without]);
    await add.evaluate(el => { for (let i = 0; i < 33; i++) el.click(); });
    assert.equal(await list.locator("li").count(), 32);
    assert(await add.isDisabled());
    await page.locator("#remove-reservation-0").click();
    assert(await add.isEnabled());
    await page.evaluate(() => {
      document.documentElement.dir = "rtl";
      for (const el of document.querySelectorAll("#reservations button,#dhcp-pool")) {
        el.textContent = (el.textContent + " ").repeat(3);
      }
    });
    for (const width of [320,1280]) {
      await page.setViewportSize({width,height:844});
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      assert.equal(await mac.evaluate(el => getComputedStyle(el).direction), "ltr");
    }
  });
});

test("saved reservations can be kept or removed after a DHCP provider change", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN", "en"]) await t.test(lang, async t => {
    const {page, network, push, interrupt, resume} = await dashboard(t, browser, lang);
    const {posts, submit} = await wiredRequests(page);
    const second = {mac:"02:00:00:00:00:ad", address:"10.42.0.121"};
    const en = lang === "en";
    const panel = page.locator("#reservations");
    const rows = panel.locator("li");
    const remove = page.locator("#remove-reservation-0");
    const gateway = page.locator("#set-gateway");
    await page.locator("#wired-toggle").click();
    assert(await panel.isHidden());
    Object.assign(network.settings, {wan_mode:"Static", wan_prefix:24, lan_prefix:24,
      resolver:"192.0.2.1", reservations:[peer,second]});
    // A lease granted during a rolled-back trial must not block an
    // unrelated change that leaves the restored reservation untouched.
    network.leases = [{...peer, mac:"02:00:00:00:00:ac", name:"other", expires:"200"}];
    push();
    await page.locator("#reservation-hint").filter({hasText:en ? /only keep or remove/ : /仅支持保留或删除/}).waitFor();
    assert(await page.locator("#dhcp-status").isHidden());
    assert(await page.locator("#add-reservation").isHidden());
    assert.equal(await rows.count(), 2);
    for (const input of await panel.locator("input").all()) assert(!(await input.isEditable()));

    async function save(expected, trial_id) {
      const ticket = {deadline:130, trial_id};
      await submit(page.locator("#apply:enabled"), "config");
      assert.deepEqual(posts.shift(), ["/api/v1/config",expected]);
      Object.assign(network, {settings:expected, ...ticket});
      push();
      const confirm = page.locator("#confirm:enabled");
      await confirm.waitFor();
      if (expected.reservations) assert(await remove.isDisabled());
      await submit(confirm, "confirm");
      assert.deepEqual(posts.shift(), ["/api/v1/confirm",ticket]);
      network.deadline = 0;
      delete network.trial_id;
      push();
      await page.locator("#result").filter({hasText:en ? "Settings saved." : "设置已保存"}).waitFor();
    }
    await gateway.fill("192.0.2.9");
    await save({...network.settings, gateway:"192.0.2.9"}, "keep");
    await remove.click();
    await gateway.fill("192.0.2.8");
    network.leases = [];
    push();
    interrupt();
    await page.locator("#remove-reservation-0:disabled").waitFor();
    resume();
    await page.locator("#remove-reservation-0:enabled").waitFor();
    assert.equal(await rows.count(), 1);
    assert.equal(await page.locator("#reservation-ip-0").inputValue(), second.address);
    assert(await gateway.evaluate(el => el === document.activeElement));
    await save({...network.settings, gateway:"192.0.2.8", reservations:[second]}, "partial");
    await remove.click();
    const {reservations, ...without} = network.settings;
    await save(without, "last");
    assert(await panel.isHidden());
    assert.equal(posts.length, 0);
  });
});

if (servicesProfile === "dhcp") test("wired guest reservations across two dashboard languages and a rollback",
  {timeout:120000}, async t => {
    const dir = await mkdtemp("/tmp/openlepus-reservations-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    const port = await loopbackPort();
    const wired = {wan:"eth1", lan:"eth0"};
    const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port, {wired});
    await router.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  http:\/\/127\.0\.0\.1:8787\/$/]);
    const zh = await admin(t, port, {services:wiredServices, router, identity:"wired"});
    const en = await secondAdmin(zh, "wired");
    const before = await networkOnReload(en);
    assert.equal(before.dhcp.storage, "Ready");
    assert.equal(before.dhcp.pool.available, 51);
    const invalid = {...before.settings, reservations:[{...peer, address:"10.42.0.99"}]};
    await localizedError(zh, "config", invalid, 422, "reservation_invalid", "zh-CN",
      "请输入有效的设备 MAC 地址和地址池内的 IP 地址。");
    await localizedError(en, "config", invalid, 422, "reservation_invalid", "en",
      "Enter a valid device MAC address and an IP address in the DHCP pool.");

    async function pending(page, address) {
      await page.locator("#apply:enabled").click();
      await router.expect(/^settings pending$/);
      for (const view of [zh,en]) {
        await view.locator("#confirm:enabled").waitFor();
        assert(await view.locator("#add-reservation").isDisabled());
        if (address) {
          assert.equal(await view.locator("#reservation-mac-0").inputValue(), peer.mac);
          assert.equal(await view.locator("#reservation-ip-0").inputValue(), address);
        } else {
          assert.equal(await view.locator("#reservation-list li").count(), 0);
        }
      }
    }
    async function confirm(page) {
      await page.locator("#confirm:enabled").click();
      await router.expect(/^settings committed$/);
      for (const view of [zh,en]) await view.locator("#add-reservation:enabled").waitFor();
    }
    await zh.locator("#wired-toggle").click();
    await zh.locator("#add-reservation").click();
    await zh.locator("#reservation-mac-0").fill(peer.mac);
    await zh.locator("#reservation-ip-0").fill(peer.address);
    await pending(zh, peer.address);
    await confirm(en);
    await en.locator("#dhcp-pool").filter({hasText:"50 of 51 available"}).waitFor();
    await zh.locator("#dhcp-pool").filter({hasText:"可用 50 / 51"}).waitFor();
    await en.locator("#reservation-ip-0").fill("10.42.0.121");
    await pending(en, "10.42.0.121");
    await router.expect(/^settings restored$/, 65000);
    for (const view of [zh,en]) {
      await view.locator("#add-reservation:enabled").waitFor();
      assert.equal(await view.locator("#reservation-ip-0").inputValue(), peer.address);
    }
    await en.locator("#remove-reservation-0").click();
    await pending(en);
    await confirm(zh);
    await zh.locator("#dhcp-pool").filter({hasText:"可用 51 / 51"}).waitFor();
    const after = await networkOnReload(en);
    assert.deepEqual(after.settings, before.settings);
    assert.deepEqual(after.dhcp, before.dhcp);
  });
