import assert from "node:assert/strict";
import test from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { chromium } from "playwright-core";
import { dashboard } from "./interface-fixture.mjs";

const uuid = n => "01234567-1234-4567-89ab-" + String(n).padStart(12, "0");
const window = writer => ({
  writer, boot:uuid(1), generation:uuid(2), evicted:0, dropped:0,
  failures:0, stale:false, entries:[],
});
const event = (seq, kind, operation = uuid(5), time = seq) => ({
  seq, first:String(time), last:String(time), count:1, kind, subject:"Wired", operation,
});

async function watch(watches, expected) {
  for (let n = 0; watches.length < expected.length && n < 100; n++) await sleep(20);
  assert.deepEqual(watches, expected);
}

test("a live operation follows its receipt and preserves a reader's place", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN", "en"]) await t.test(lang, async t => {
    const en = lang === "en";
    const {page, watches, history, interrupt, resume} = await dashboard(t, browser, lang);
    await page.setViewportSize({width:320, height:740});
    const summary = page.locator("#diagnostics summary");
    const list = page.locator("#activity-rows");
    const status = page.locator("#activity-status");
    const steps = page.locator("#wired-steps");
    const field = page.locator("#set-lan");
    const manager = window("Manager"), network = window("Network");
    const send = () => history({manager, network});
    assert.deepEqual(watches, []);
    await summary.click();
    await watch(watches, ["1"]);
    send();
    await status.filter({hasText:en ? "No matching" : "还没有"}).waitFor();
    await page.locator("#wired-toggle").click();
    await field.fill("10.42.0.2");
    let posts = 0;
    const acknowledgment = en ? "Review the trial settings before saving." : "请核对试用设置，再确认保存。";
    await page.route("**/api/v1/config", route => {
      posts++;
      return route.fulfill({status:202, headers:{
        "X-OpenLepus-Code":"switching", "X-OpenLepus-Operation":uuid(5),
      }, body:acknowledgment});
    });
    const delayed = Promise.withResolvers();
    await page.route("**/api/v1/config", route => { delayed.resolve(route); }, {times:1});
    await page.locator("#apply").click();
    const old = await delayed.promise;
    await page.locator("#apply").click();
    await field.fill("10.42.0.3");
    manager.entries = [event(1,"Checking"), event(2,"Accepted")];
    network.entries = [event(1,"Applying",uuid(5),2)];
    send();
    await steps.filter({hasText:en ? "Applying changes" : "正在应用"}).waitFor();
    const first = await steps.innerText();
    assert.match(first, en ? /accepted/ : /已接受/);
    assert(first.indexOf(en ? "accepted" : "已接受") < first.indexOf(en ? "Applying" : "正在应用"));
    const finished = page.waitForEvent("requestfinished", request => request === old.request());
    await old.fulfill({status:409, headers:{
      "X-OpenLepus-Code":"busy", "X-OpenLepus-Operation":uuid(6),
    }, body:"late rejection"});
    await finished;
    manager.entries.push(event(3,"Rejected",uuid(6)));
    network.entries.push(event(2,"TrialActive",uuid(5),3));
    send();
    send();
    await steps.filter({hasText:en ? "Trial active" : "试用已生效"}).waitFor();
    assert.doesNotMatch(await steps.innerText(), /rejected|被拒绝|Device activity|设备操作/i);
    assert.equal(await page.locator("#result").textContent(), acknowledgment);
    assert.equal(await list.locator("li").count(), 5);
    assert.equal(await field.inputValue(), "10.42.0.3");
    assert(await field.evaluate(input => input === document.activeElement));
    // Another operator can finish this trial. The receipt still identifies
    // our activation, while the controller reports a separate device result.
    network.entries.push(event(3,"Confirmed",uuid(7),4));
    send();
    await steps.filter({hasText:en ? "Confirmed and saved" : "已确认并保存"}).waitFor();
    assert.match(await steps.innerText(), en ? /Device activity/ : /设备操作/);
    assert.doesNotMatch(await steps.innerText(), /awaiting confirmation|等待确认/);
    assert(await field.evaluate(input => input === document.activeElement));
    network.entries = Array.from({length:32}, (_, i) =>
      event(i+1, "SaveFailed", uuid(7), i+10));
    send();
    await list.locator("li").nth(34).waitFor({state:"attached"});
    const position = await list.evaluate(el => { el.scrollTop = 140; return el.scrollTop; });
    assert(position > 0);
    network.evicted++;
    network.entries.shift();
    network.entries.push(event(33,"Confirmed",uuid(7),42));
    send();
    const more = page.locator("#activity-more");
    await more.filter({hasText:"(1)"}).waitFor();
    assert.equal(await list.evaluate(el => el.scrollTop), position);
    await status.filter({hasText:en ? "missing" : "缺失"}).waitFor();
    await more.click();
    assert.equal(await list.evaluate(el => el.scrollTop), 0);
    assert.match(await list.locator("li").first().innerText(), en ? /Confirmed and saved/ : /已确认并保存/);
    // An unreadable writer can restart while the other one stays live.
    await list.evaluate(el => { el.scrollTop = 90; });
    history({manager});
    await status.filter({hasText:en ? "out of date" : "暂未更新"}).waitFor();
    Object.assign(network, window("Network"), {generation:uuid(8)});
    send();
    await status.filter({hasText:en ? "New activity" : "新会话"}).waitFor();
    assert.equal(await list.locator("li").count(), 3);
    assert.equal(await list.evaluate(el => el.scrollTop), 0);
    interrupt();
    await page.locator("#status[data-state=stale]").waitFor({state:"attached"});
    history(null);
    await status.filter({hasText:en ? "unavailable" : "无法读取"}).waitFor();
    send();
    await status.filter({hasNotText:en ? "unavailable" : "无法读取"}).waitFor();
    assert(await page.locator("#apply").isDisabled());
    resume();
    await summary.click();
    assert.deepEqual(watches, ["1"], "a second open view shares the watch");
    await page.locator("#wired-toggle").click();
    await watch(watches, ["1", null]);
    await summary.click();
    await watch(watches, ["1", null, "2"]);
    history({network}, "1");
    history({manager:{...window("Manager"), boot:uuid(9)}, network:{...window("Network"), boot:uuid(9)}});
    await status.filter({hasText:en ? "No matching" : "还没有"}).waitFor();
    assert.equal(await list.locator("li").count(), 0);
    assert.equal(posts, 1);
    // A pending upload cannot borrow the result from an earlier system job.
    await page.locator("#update-toggle").click();
    manager.entries = [{...event(1,"Confirmed"), subject:"SystemConfirm"}];
    network.entries = [];
    send();
    const update = page.locator("#update-steps");
    await update.filter({hasText:en ? "Confirmed and saved" : "已确认并保存"}).waitFor();
    const upload = Promise.withResolvers();
    await page.route("**/api/v1/update", route => { upload.resolve(route); });
    await page.locator("#bundle").setInputFiles({
      name:"synthetic.bin", mimeType:"application/octet-stream", buffer:Buffer.alloc(64),
    });
    await page.locator("#install").click();
    const route = await upload.promise;
    const received = {...event(2,"Receiving",uuid(11)), subject:"Update"};
    manager.entries.push(received);
    send();
    await update.filter({hasText:en ? "Sending request" : "正在提交请求"}).waitFor();
    assert.doesNotMatch(await update.innerText(), /Confirmed and saved|已确认并保存/);
    manager.entries.push({...event(3,"Rejected",uuid(11)), subject:"Update"});
    send();
    await route.fulfill({status:422, headers:{
      "X-OpenLepus-Code":"update_invalid", "X-OpenLepus-Operation":uuid(11),
    }, body:"invalid"});
    await update.filter({hasText:en ? "Request rejected" : "请求被拒绝"}).waitFor();
    assert.doesNotMatch(await update.innerText(), /Confirmed and saved|已确认并保存/);
    await page.evaluate(() => { document.documentElement.dir = "rtl"; });
    manager.entries = [manager.entries[0], event(2, "Accepted")];
    send();
    await list.locator("li").first().waitFor();
    await page.locator("#activity-network").click();
    assert.equal(await list.locator("li").count(), 1);
    await page.locator("#activity-system").click();
    assert.equal(await page.locator("#activity-system").getAttribute("aria-pressed"), "true");
    assert.equal(await list.locator("li").count(), 1);
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  });
  for (const lang of ["zh-CN", "en"]) await t.test(lang + " writing during a network gap", async t => {
    const {page, push, watches, history, progress, interrupt, closeHistory} = await dashboard(t, browser, lang);
    const summary = page.locator("#diagnostics summary");
    const bar = page.locator("#write-progress");
    const writing = percent => ["Writing", {percent}];
    const expectWrite = async percent => {
      const label = lang === "en" ? "Writing system image" : "正在写入系统镜像";
      await page.locator("#maintenance").filter({hasText:label + " · " + percent + "%"}).waitFor();
      assert(await bar.isVisible());
      assert.equal(await bar.evaluate(el => el.value), percent / 100);
    };
    await summary.click();
    await watch(watches, ["1"]);
    push({"system.maintenance":writing(35)});
    await expectWrite(35);
    const updated = await page.locator("#updated").textContent();
    interrupt();
    await page.locator("#status[data-state=stale]").waitFor();
    assert(await bar.isHidden());
    progress(writing(45));
    await expectWrite(45);
    interrupt();
    history({network:window("Network")});
    await page.locator("#activity-status").filter({hasText:/No matching|还没有/}).waitFor();
    await expectWrite(45);
    assert.equal(await page.locator("#updated").textContent(), updated);
    assert.equal(await page.locator("#status").getAttribute("data-state"), "stale");
    assert(await page.locator("#apply").isDisabled());
    await summary.click();
    await watch(watches, ["1", null]);
    assert(await bar.isHidden());
    await summary.click();
    await watch(watches, ["1", null, "2"]);
    progress(writing(50), "1");
    history({network:{...window("Network"), entries:[event(1, "Applying")]}});
    await page.locator("#activity-rows li").first().waitFor();
    assert(await bar.isHidden());
    progress(writing(55));
    await expectWrite(55);
    progress("Idle");
    await bar.waitFor({state:"hidden"});
    assert(await page.locator("#apply").isDisabled());
    progress(writing(60));
    await expectWrite(60);
    await closeHistory(1011, "Reconnect");
    await watch(watches, ["1", null, "2", "2"]);
    await page.locator("#status[data-state=fresh]").waitFor();
    await expectWrite(35);
  });
  for (const lang of ["zh-CN", "en"]) await t.test(lang + " live readings survive a rejected history watch", async t => {
    const {page, watches, network, push, history, closeHistory} = await dashboard(t, browser, lang);
    const summary = page.locator("#diagnostics summary");
    await summary.click();
    await watch(watches, ["1"]);
    // Only the exact command rejection can stop replay of a pending watch.
    await closeHistory(1008, "Other policy");
    await watch(watches, ["1", "1"]);
    await closeHistory(1011, "Invalid dashboard command");
    await watch(watches, ["1", "1", "1"]);
    network.lan.address = "10.42.0.9/24";
    await closeHistory(1008, "Invalid dashboard command");
    await page.locator("#lan-ip").filter({hasText:"10.42.0.9/24"}).waitFor();
    await page.locator("#status[data-state=fresh]").waitFor();
    await summary.click();
    await summary.click();
    await page.locator("#activity-status").filter({
      hasText:lang === "en" ? "Activity unavailable" : "暂时无法读取记录",
    }).waitFor();
    assert(await page.locator("#apply").isEnabled());
    network.lan.address = "10.42.0.10/24";
    push();
    await page.locator("#lan-ip").filter({hasText:"10.42.0.10/24"}).waitFor();
    assert.deepEqual(watches, ["1", "1", "1"]);
    await page.reload();
    await page.locator("#status[data-state=fresh]").waitFor();
    await page.locator("#wired-toggle").click();
    await watch(watches, ["1", "1", "1", "1"]);
    history({network:{...window("Network"), entries:[event(1, "Applying")]}});
    await page.locator("#wired-steps").filter({
      hasText:lang === "en" ? "Applying changes" : "正在应用",
    }).waitFor();
  });
});
