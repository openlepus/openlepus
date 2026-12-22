import assert from "node:assert/strict";
import test from "node:test";
import { chromium } from "playwright-core";
import { dashboard } from "./interface-fixture.mjs";
import { watchUpload } from "./recovery.mjs";

test("Rescue reads the upload response without another animation frame", {timeout:10000}, async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  const page = await browser.newPage();
  await page.addInitScript(() => { window.requestAnimationFrame = () => 0; });
  const pending = Promise.withResolvers();
  await page.route("**/*", route => {
    if (route.request().method() === "POST") return pending.resolve(route);
    return route.fulfill({contentType:"text/html", body:"<title>Rescue</title>"});
  });
  await page.goto("http://127.0.0.1/");
  const missing = await watchUpload(page);
  await assert.rejects(missing(), /did not start an upload/);
  const finish = await watchUpload(page);
  await page.evaluate(() => {
    const request = new XMLHttpRequest();
    request.open("POST", "/install");
    request.send("fixture");
  });
  const response = finish();
  const route = await pending.promise;
  const text = "received\nverified\ninstalled\n";
  await route.fulfill({status:200, body:text});
  assert.deepEqual(await response, {status:200, text});
});

test("local setup uses the device address and the existing wired trial", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) for (const forwarded of [false, true]) {
    await t.test(lang + (forwarded ? " forwarded" : " direct"), async t => {
      // The fixture intercepts every request, including on a simulated LAN.
      const original = "10.42.0.1", next = "10.42.0.2";
      const origin = forwarded ? "https://127.0.0.1:9443" : "https://" + original;
      const {page, network, push, tick, interrupt, resume} = await dashboard(t, browser, lang, {origin});
      const en = lang === "en";
      const setup = page.locator("#setup");
      const edit = page.locator("#setup-edit");
      const address = page.locator("#set-lan");
      const result = page.locator("#result");
      assert(await setup.isHidden(), "older and configured devices skip setup");
      network.setup_lan = original;
      network.leases = [{name:"client", mac:"02:00:00:00:02:01", address:"10.42.0.120", expires:"3600"}];
      push();
      await page.locator("#setup[data-state=ready]").waitFor();
      assert.equal(await setup.locator("h2").textContent(), en ? "Set up this router" : "首次设置");
      assert.equal(await page.locator("#setup-address").textContent(), "https://" + original + "/");
      for (const width of [320,390,800,1280]) for (const colorScheme of ["dark","light"]) {
        await page.setViewportSize({width,height:844});
        await page.emulateMedia({colorScheme});
        assert(await edit.evaluate(button => button.offsetHeight >= 44 &&
          button.offsetWidth >= 44 && document.documentElement.scrollWidth <= innerWidth));
        if (width <= 800 && !en) assert(await page.locator("#wifi-toggle").evaluate(button =>
          button.getBoundingClientRect().bottom <= innerHeight), "keep network controls in view");
      }
      await page.setViewportSize({width:320,height:844});
      await edit.press("Enter");
      assert(await address.evaluate(input => input === document.activeElement));
      assert.match(await page.locator("#setup-guide").innerText(), en ? /No internet/ : /无需接入外网/);
      await address.fill(network.settings.first);
      await page.locator("#apply").tap();
      assert.match(await result.textContent(), en ? /DHCP pool/ : /地址池/);
      assert(await page.locator("#setup-reconnect").isHidden());
      await address.fill(next);
      await page.route("**/api/v1/config", route => {
        assert.equal(route.request().postDataJSON().lan, next);
        return route.fulfill({status:202, headers:{"X-OpenLepus-Code":"switching"}, body:"accepted"});
      }, {times:1});
      await page.locator("#apply").tap();
      await result.filter({hasText:"accepted"}).waitFor();
      network.wired_request = "Apply";
      push();
      await page.locator("#setup-edit:disabled").waitFor();
      const route = await page.locator("#setup-route").innerText();
      assert.match(route, forwarded ? (en ? /forwarding/ : /本机转发/) : (en ? /fingerprint/ : /证书指纹/));
      if (!forwarded) assert.match(route, en ? /original certificate fingerprint/ : /原证书指纹/);
      interrupt();
      await page.locator("#status[data-state=stale]").waitFor();
      for (const [id,ip] of [["next",next],["fallback",original]]) {
        const item = page.locator("#setup-" + id);
        assert.equal(await item.innerText(), "https://" + ip + "/");
        assert.equal(await item.getAttribute("href"), forwarded ? null : "https://" + ip + "/");
      }
      delete network.wired_request;
      network.settings.lan = next;
      network.deadline = 130;
      network.trial_id = "trial";
      resume();
      await page.locator("#setup[data-state=review]").waitFor();
      await page.locator("#setup-next").waitFor();
      assert.equal(await page.locator("#setup-address").textContent(), "https://" + next + "/");
      await edit.tap();
      assert(await page.locator("#confirm").evaluate(input => input === document.activeElement));
      assert.match(await page.locator("#setup-guide").innerText(), en ? /Confirm and save/ : /确认保存/);
      tick(130);
      await page.locator("#confirm:disabled").waitFor();
      assert(await edit.isDisabled());
      network.deadline = 0;
      delete network.trial_id;
      network.settings.lan = original;
      push();
      await page.locator("#setup[data-state=ready]").waitFor();
      assert.match(await result.textContent(), en ? /restored/ : /已恢复/);
      assert(await page.locator("#setup-reconnect").isHidden());
      network.deadline = 160;
      network.trial_id = "retry";
      push();
      await page.locator("#confirm:enabled").waitFor();
      network.deadline = 0;
      delete network.trial_id;
      delete network.setup_lan;
      push();
      await setup.waitFor({state:"hidden"});
      assert.match(await result.textContent(), en ? /saved/ : /已保存/);
      await page.locator("#update-toggle").click();
      await page.locator("#show-reset").click();
      const reset = await page.locator("#reset-form").innerText();
      assert(reset.includes(original));
      assert.match(reset, en ? /original certificate fingerprint/ : /原证书指纹/);
      assert.match(reset, en ? /setup card if available/ : /如有设置卡/);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    });
  }
  for (const lang of ["zh-CN","en"]) await t.test(lang + " reconciles missed setup trials", async t => {
    const {page, network, push, tick, interrupt, resume} =
      await dashboard(t, browser, lang, {origin:"https://10.42.0.1"});
    const result = page.locator("#result");
    const link = page.locator("#setup-next");
    network.setup_lan = network.settings.lan;
    push();
    await page.locator("#setup-edit").click();
    await page.locator("#set-lan").fill("10.42.0.2");
    await page.route("**/api/v1/config", route => route.fulfill({
      status:202, headers:{"X-OpenLepus-Code":"switching"}, body:"accepted",
    }), {times:1});
    await page.locator("#apply").click();
    await result.filter({hasText:"accepted"}).waitFor();
    // A reading before the owner's queue is visible must not erase guidance.
    tick(101);
    await page.locator('#uptime[data-seconds="101"]').waitFor();
    assert(await link.isVisible());
    interrupt();
    await page.locator("#status[data-state=stale]").waitFor();
    assert(await link.isVisible());
    // No queued or active trial reached this browser before rollback.
    resume();
    await page.locator("#status[data-state=fresh]").waitFor();
    assert(await link.isHidden());
    assert.equal(await result.textContent(), "");
    assert(await page.locator("#setup[data-state=ready]").isVisible());

    network.deadline = 140;
    network.trial_id = "observed";
    network.settings.lan = "10.42.0.2";
    push();
    await page.locator("#confirm:enabled").waitFor();
    interrupt();
    await page.locator("#status[data-state=stale]").waitFor();
    // Another window kept this LAN address but confirmed a different plan.
    network.settings.first = "10.42.0.110";
    network.deadline = 0;
    delete network.trial_id;
    delete network.setup_lan;
    resume();
    await page.locator("#status[data-state=fresh]").waitFor();
    assert(await page.locator("#setup").isHidden());
    assert.equal(await result.textContent(), lang === "en" ? "Trial ended." : "试用已结束。");
  });
  await t.test("expanded labels and RTL keep LAN values readable", async t => {
    const {page, network, push} = await dashboard(t, browser, "en");
    network.setup_lan = network.settings.lan;
    network.wireless.ssid = "منزل-Lab 5G";
    push();
    await page.locator("#setup[data-state=ready]").waitFor();
    await page.evaluate(() => {
      document.documentElement.dir = "rtl";
      for (const item of document.querySelectorAll("#setup-edit,.setup-ready")) {
        item.textContent = "[" + item.textContent.repeat(2) + "]";
      }
    });
    await page.locator("#setup-edit").tap();
    for (const width of [320,1280]) {
      await page.setViewportSize({width,height:844});
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      assert.equal(await page.locator("#wifi-name").textContent(), network.wireless.ssid);
      assert.equal(await page.locator("#set-lan").inputValue(), network.setup_lan);
      assert.equal(await page.locator("#setup-address").evaluate(el => getComputedStyle(el).direction), "ltr");
    }
  });
});

test("wired IPv4 drafts validate locally and survive live lease changes", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN", "en"]) {
    await t.test(lang, async t => {
      const {page, network, push} = await dashboard(t, browser, lang);
      const en = lang === "en";
      const field = id => page.locator("#set-" + id);
      const fill = (id, text) => field(id).fill(text);
      const invalid = async (zh, english) => {
        // dashboard() rejects any POST. The device never sees an invalid draft.
        await page.locator("#apply").click();
        assert.equal(await page.locator("#result").textContent(), en ? english : zh);
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      };
      await page.locator("#wired-toggle").click();
      assert.equal(await field("wan-prefix").inputValue(), "24");
      assert.equal(await field("lan-prefix").inputValue(), "24");
      assert.equal(await field("resolver").inputValue(), network.settings.resolver);
      for (const [width, colorScheme] of [[320,"dark"], [1024,"light"]]) {
        await page.setViewportSize({width,height:844});
        await page.emulateMedia({colorScheme});
        for (const id of ["lan-prefix","wan-prefix","resolver"]) {
          const input = field(id);
          assert(await input.isVisible());
          assert(await input.evaluate(el => el.labels[0].textContent.trim().length > 0));
        }
        await fill("wan-prefix", "31");
        await invalid("外网前缀长度须为 1 至 30 的整数", "Enter a WAN prefix length from 1 to 30.");
        await fill("wan-prefix", "26");
        await fill("gateway", "192.0.2.65");
        await invalid("网关须为外网子网内的另一个可用地址", "Use a different host address in the WAN subnet for the gateway.");
        await fill("gateway", "192.0.2.1");
        await fill("lan-prefix", "0");
        await invalid("局域网前缀长度须为 1 至 30 的整数", "Enter a LAN prefix length from 1 to 30.");
        await fill("lan-prefix", "23");
        await fill("resolver", "10.42.1.2");
        await invalid("请使用可通过外网访问的上游 DNS 地址", "Use an upstream DNS address reachable through the WAN.");
        await fill("resolver", "192.0.2.9");
      }
      await fill("wan", "10.42.1.3");
      await fill("gateway", "10.42.1.1");
      await invalid("外网、局域网和无线子网不能重叠", "WAN, LAN and wireless subnets must not overlap.");
      await fill("wan", "192.0.2.3");
      await fill("gateway", "192.0.2.1");
      await fill("lan", "10.42.0.90");
      network.leases = [{name:"new", address:"10.42.0.90", mac:"02:00:00:00:00:90", expires:"130"}];
      push();
      await page.locator("#leases").filter({hasText:"10.42.0.90"}).waitFor();
      assert(await field("lan").evaluate(el => document.activeElement === el));
      assert.equal(await field("lan-prefix").inputValue(), "23");
      assert.equal(await field("resolver").inputValue(), "192.0.2.9");
      await invalid("管理地址与已分配的租约冲突", "The management address conflicts with an active lease.");
    });
  }
});

test("WAN leases expire on device time without replacing a wired draft", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN", "en"]) {
    await t.test(lang, async t => {
      const {page, network, tick} = await dashboard(t, browser, lang);
      const en = lang === "en";
      await page.setViewportSize({width:320,height:844});
      await page.emulateMedia({colorScheme:en ? "dark" : "light"});
      await page.locator("#wired-toggle").click();
      const mode = page.getByRole("checkbox", {
        name:en ? "Obtain WAN settings via DHCP" : "通过 DHCP 获取外网设置",
      });
      const source = page.locator("#wan-source");
      assert.equal(await source.textContent(), en ? "Static" : "静态");
      const resolver = page.locator("#set-resolver");
      await resolver.fill("192.0.2.9");
      await mode.check();
      for (const id of ["wan", "wan-prefix", "resolver", "gateway"]) {
        assert(await page.locator("#set-" + id).isHidden());
      }
      await mode.uncheck();
      assert.equal(await resolver.inputValue(), "192.0.2.9");
      network.settings.wan_mode = "Dhcp";
      network.uplink = {state:"Waiting"};
      network.wan.address = "";
      tick(101);
      await source.filter({hasText:en ? "DHCP · Waiting" : "DHCP · 等待中"}).waitFor();
      assert(await mode.isChecked());
      const draft = page.locator("#set-first");
      await draft.fill("10.42.0.123");
      network.uplink = {state:"Bound", address:{address:"198.51.100.60", prefix:25},
        gateway:"198.51.100.1", resolver:"203.0.113.54", expires_at:"160"};
      network.wan.address = "198.51.100.60/25";
      tick(102);
      await source.filter({hasText:en ? "DHCP · Bound" : "DHCP · 已获取"}).waitFor();
      assert.equal(await page.locator("#wan-ip").textContent(), "198.51.100.60/25");
      assert.equal(await page.locator("#wan-resolver").textContent(), "203.0.113.54");
      assert.equal(await page.locator("#gateway-target").textContent(), "198.51.100.1");
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      // Leave the last observation in place. A late update cannot extend a lease.
      tick(160);
      await source.filter({hasText:en ? "DHCP · Expired" : "DHCP · 已失效"}).waitFor();
      for (const id of ["wan-ip", "gateway-target", "wan-resolver"]) {
        assert.equal(await page.locator("#" + id).textContent(), "—");
      }
      assert.equal(await draft.inputValue(), "10.42.0.123");
      assert(await draft.evaluate(el => document.activeElement === el));
      await mode.uncheck();
      assert.equal(await resolver.inputValue(), network.settings.resolver);
    });
  }
});

test("network observations use the device clocks and preserve unknown results", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN", "en"]) {
    await t.test(lang + " read-only radio summary works without an editor", async t => {
      const {page, network, push, interrupt, resume} = await dashboard(t, browser, lang, {radioOnly:true});
      assert.equal(await page.locator("input").count(), 0);
      assert.equal(await page.locator("#wifi-name").textContent(), network.wireless.ssid);
      await page.locator("#wifi-state[data-state=up]").waitFor();
      interrupt();
      await page.locator("#wifi-state[data-state=unknown]").waitFor();
      resume();
      await page.locator("#wifi-state[data-state=up]").waitFor();
      delete network.wireless;
      network.evidence.radio = {source:"Inventory", at:"100", state:"Absent", stations_known:false};
      push();
      await page.locator("#wifi-state[data-state=absent]").waitFor();
      assert.equal(await page.locator("#wifi-name").textContent(), "");
    });
    await t.test(lang, async t => {
      const {page, network, push, tick, interrupt, resume} = await dashboard(t, browser, lang);
      const en = lang === "en";
      const state = (id, value) => page.locator("#"+id+"[data-state="+value+"]").waitFor();
      const content = id => page.locator("#"+id).textContent();
      const {evidence, wireless} = network;
      const mac = "02:00:00:00:01:02";
      const expired = en ? "Expired" : "已过期";
      const unknown = en ? "Expiry unknown" : "有效期未知";
      const lifetime = () => page.locator("#leases li :last-child").allTextContents();
      assert.equal(await content("internet"), en ? "Internet access unverified" : "公网连通性未验证");
      assert.equal(await content("lease-count"), "0");
      network.online = false; // An undated flag cannot override a timed ping.
      evidence.wired_dhcp_epoch = "2000000000";
      network.leases = ["1999999999","0","2000000003"].map((expires, i) => ({
        name:"device-"+i, address:"10.42.0.10"+i, mac:i ? "02:00:00:00:02:0"+i : mac, expires,
      }));
      wireless.stations = [mac];
      tick(101);
      await page.locator("#wifi-clients").filter({hasText:mac}).waitFor();
      assert.equal(await content("lease-count"), "3");
      assert.equal(await content("gateway-target"), evidence.gateway_ping.target);
      assert.equal(await content("wan-link"), en ? "Gateway reachable" : "网关可达");
      assert.match(await content("wifi-when"), en ? /Access point.*1 s ago/ : /接入点.*1 秒前/);
      assert.deepEqual((await lifetime()).slice(0,2), [expired, en ? "No expiry" : "永久租约"]);
      assert.match((await lifetime())[2], en ? /2.*left/ : /剩余.*2/);
      wireless.stations = [];
      tick(105);
      await page.locator("#wifi-clients").filter({hasText:en ? "No associated stations" : "暂无关联设备"}).waitFor();
      assert.equal(await content("lease-count"), "3");
      assert.equal((await lifetime())[2], expired);
      await state("wan-link","up");
      tick(106);
      for (const id of ["gateway-when","wifi-when","lease-when"]) {
        await state(id, "expired");
        assert.match(await content(id), en ? /Stale · 6 s ago/ : /已过期 · 6 秒前/);
      }
      assert.equal(await page.locator("#controller").getAttribute("data-state"), "current");
      assert(await page.locator("#apply").isEnabled());
      assert.deepEqual(await lifetime(), [unknown,unknown,unknown]);
      await state("wan-link","unknown");
      await state("wifi-state","unknown");

      evidence.sampled_at = evidence.radio.at = evidence.gateway_ping.at = "106";
      evidence.radio.stations_known = false;
      evidence.gateway_ping.result = "Unverified";
      push();
      await state("wifi-state","up");
      assert.equal(await content("wifi-clients"), en ? "Station list unavailable" : "关联列表不可用");
      assert.equal(await content("wan-link"), en ? "Gateway unknown" : "网关状态未知");
      evidence.gateway_ping.result = "Reply";
      network.settings.gateway = "192.0.2.3";
      push();
      await state("gateway-when","unknown");
      assert.equal(await content("gateway-target"), network.settings.gateway);
      await state("wan-link","unknown");
      for (const [value, expected] of [["Unready","unready"],["Unknown","unknown"],["Disabled","disabled"]]) {
        evidence.radio.state = value;
        wireless.enabled = value !== "Disabled";
        push();
        await state("wifi-state",expected);
      }
      delete network.wireless;
      evidence.radio = {source:"Inventory",state:"Absent",stations_known:false,at:"106"};
      push();
      await state("wifi-state","absent");
      assert.equal(await content("wifi-state"), en ? "No radio detected" : "未检测到无线设备");
      assert.match(await content("wifi-when"), en ? /Radio inventory/ : /硬件清单/);
      assert(await page.locator("#wifi-toggle").isHidden());
      assert(await page.locator("#apply").isEnabled());
      evidence.radio.state = "Unknown";
      network.leases = [];
      delete evidence.wired_dhcp_epoch;
      push();
      await state("wifi-state","unknown");
      assert.equal(await content("wifi-state"), en ? "Status unavailable" : "状态不可用");
      assert.equal(await content("lease-count"), "—");
      assert.equal(await content("lease-empty"), en ? "Lease table unavailable" : "无法读取租约");
      assert(await page.locator("#wifi-apply").isDisabled());

      // Older managers can provide settings and an online flag without evidence.
      delete network.evidence;
      network.online = wireless.enabled = true;
      wireless.stations = [mac];
      network.wireless = wireless;
      push();
      await state("wifi-when","unknown");
      await state("wifi-state","unknown");
      await state("wan-link","unknown");
      assert(!(await content("wifi-clients")).includes(mac));
      network.evidence = evidence;
      network.settings.gateway = evidence.gateway_ping.target;
      evidence.radio = {source:"AccessPoint",state:"Ready",stations_known:true,at:"106"};
      evidence.wired_dhcp_epoch = "2000000006";
      push();
      await state("wan-link","up");
      interrupt();
      await state("status","stale");
      for (const id of ["gateway-when","wifi-when","lease-when"]) await state(id,"unknown");
      resume();
      await state("wan-link","up");
      await state("wifi-state","up");
      assert.equal(await content("lease-count"), "0");
      assert.equal(await content("internet"), en ? "Internet access unverified" : "公网连通性未验证");
    });
  }
});

test("network controls fit above lease and DNS details", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page, network, push, tick} = await dashboard(t, browser, lang);
    const mac = "02:00:00:00:01:02";
    network.leases = [{name:"client", mac:"02:00:00:00:02:01", address:"10.42.0.120", expires:"3600"}];
    network.wireless.stations = [mac];
    const wired = {at:"100", readiness:"Ready", local_only:false, has_resolver:true,
      queries:"12", cache_hits:"3", local_hits:"4", forwarded:"5", timeouts:"0",
      servfail:"0", refused:"0", other_failures:"0", alternate_attempts:"0", alternate_successes:"0"};
    network.dns = {wired, wireless:{...wired, local_only:true, has_resolver:false}};
    await push();
    await page.locator("#wifi-clients").filter({hasText:mac}).waitFor();
    await page.locator("#dns-wireless-local").waitFor();
    await page.locator("#dns-wired-local").waitFor();
    assert.equal(await page.locator("#leases li:visible").count(), 1);
    for (const sampled of [false,true]) {
      if (sampled) {
        tick(101);
        await page.locator("#traffic-plot[data-points='1']").waitFor();
      }
      for (const width of [320,390,800,1280]) for (const colorScheme of ["dark","light"]) {
        await page.setViewportSize({width,height:844});
        await page.emulateMedia({colorScheme});
        const bounds = await page.evaluate(() => ["wifi-toggle","wired-toggle"].map(id => {
          const {top,bottom,left,right,width,height} = document.getElementById(id).getBoundingClientRect();
          return {id,top,bottom,left,right,width,height};
        }));
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
        for (const b of bounds) assert(b.top >= 0 && b.bottom <= 844 && b.left >= 0 &&
          b.right <= width && b.width >= 44 && b.height >= 44, JSON.stringify(b));
      }
    }
  });
});

test("DNS distinguishes local checks, upstream results and missing counters", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page, network, tick, push, interrupt, resume} = await dashboard(t, browser, lang);
    const en = lang === "en";
    const wired = page.locator("#dns-wired"), radio = page.locator("#dns-wireless");
    const state = (selector, value) => page.locator(selector + '[data-state="' + value + '"]').waitFor({state:"attached"});
    const check = async (id, expected) => {
      await page.locator("#dns-" + id).filter({hasText:expected}).waitFor();
      assert.equal(await page.locator("#dns-" + id).textContent(), expected);
    };
    const missing = en ? "Readings unavailable" : "观测数据不可用";
    const ready = en ? "Local service ready" : "本地服务就绪";
    const unknown = en ? "No recent upstream result" : "暂无近期上游结果";
    assert(await page.locator("#dns").isHidden(), "no DNS measurements");
    network.dns = {};
    push();
    await check("wired-local", missing);
    await check("wireless-local", missing);
    const empty = {
      at:"100", readiness:"Ready", local_only:false, has_resolver:true,
      queries:"0", cache_hits:"0", local_hits:"0", forwarded:"0", timeouts:"0",
      servfail:"0", refused:"0", other_failures:"0", alternate_attempts:"0", alternate_successes:"0",
    };
    const sample = network.dns.wired = {...empty};
    network.dns.wireless = {...empty, local_only:true, has_resolver:false};
    await push();
    await check("wired-local", ready);
    await check("wired-upstream", unknown);
    await check("wireless-upstream", en ? "Local only" : "仅限本地解析");
    await wired.locator("summary").press("Enter");
    await radio.locator("summary").tap();
    await check("wired-queries", "0");
    await check("wireless-local-hits", "0");
    assert.equal(await radio.locator("dt:visible").count(), 3);
    assert.equal(await wired.locator("dt:visible").count(), 11);
    assert.equal(await wired.locator("dt").nth(3).textContent(), en ? "Local overload rejections" : "本地过载拒绝");
    // A missing counter must leave the other readings visible.
    await check("wired-capacity-rejections", en ? "Not reported" : "未上报");
    sample.capacity_rejections = "0";
    push();
    await check("wired-capacity-rejections", "0");
    Object.assign(sample, {queries:"18446744073709551615", cache_hits:"1024", local_hits:"4",
      capacity_rejections:"12", forwarded:"5", timeouts:"6", servfail:"7", refused:"8", other_failures:"9",
      alternate_attempts:"3", alternate_successes:"2", upstream:"Timeout", upstream_at:"95"});
    push();
    await check("wired-upstream", en ? "Upstream timed out" : "上游超时");
    await check("wired-local", ready);
    assert.deepEqual(await wired.locator("dd").allTextContents(), [
      "18,446,744,073,709,551,615", "4", "1,024", "12", "5", "6", "7", "8", "9", "3", "2",
    ]);
    delete sample.capacity_rejections;
    push();
    await check("wired-capacity-rejections", en ? "Not reported" : "未上报");
    await check("wired-servfail", "7");
    assert.equal(await page.locator("#service-health").textContent(), "");
    // Stretch static labels independently of the live values.
    await wired.locator("dt,strong").evaluateAll(labels => {
      for (const label of labels) label.textContent = (label.textContent + " ").repeat(2);
    });
    for (const colorScheme of ["light","dark"]) {
      await page.emulateMedia({colorScheme});
      for (const width of [320,390,800,1280]) {
        await page.setViewportSize({width,height:844});
        for (const dir of ["rtl","ltr"]) {
          assert(await page.evaluate(dir => {
            document.documentElement.dir = dir;
            return document.documentElement.scrollWidth <= innerWidth &&
              document.querySelector("#dns-wired summary").offsetHeight >= 44;
          }, dir), width + " " + colorScheme + " " + dir);
        }
      }
    }

    await page.locator("#wired-toggle").click();
    const draft = page.locator("#set-lan");
    await draft.fill("10.42.0.9");
    tick(101);
    await check("wired-upstream", unknown);
    await check("wired-cache-hits", "1,024");
    assert(await draft.evaluate(el => el === document.activeElement));
    assert.equal(await draft.inputValue(), "10.42.0.9");
    sample.has_resolver = false;
    push();
    await check("wired-upstream", en ? "No upstream server" : "无上游服务器");
    Object.assign(sample, {has_resolver:true, upstream:"Answer", upstream_at:"100", readiness:"TimedOut"});
    push();
    await check("wired-local", en ? "Local check timed out" : "本地检查超时");
    await check("wired-upstream", en ? "Upstream answered" : "上游已应答");
    network.evidence.radio.state = "Disabled";
    network.evidence.radio.stations_known = false;
    push();
    await check("wireless-local", en ? "Disabled" : "已停用");
    assert(await radio.locator("dl").isHidden());
    tick(106);
    await check("wired-local", en ? "Stale · 6 s ago" : "已过期 · 6 秒前");
    assert(await wired.locator("dl").isHidden());
    network.evidence.sampled_at = sample.at = "106";
    sample.readiness = "Ready";
    push();
    await check("wired-local", ready);
    await check("wired-upstream", unknown);
    network.controller = "Stale";
    push();
    await check("wired-local", missing);
    assert(await wired.locator("dl").isHidden());
    network.controller = "Current";
    resume();
    await check("wired-local", ready);
    interrupt();
    await state("#status","stale");
    await check("wired-local", missing);
    assert.equal(await wired.locator("dd").first().textContent(), "");
    delete network.dns.wired;
    resume();
    await state("#status","fresh");
    await check("wired-local", missing);
    network.dns.wired = {...empty, at:"106"};
    push();
    await check("wired-queries", "0");
    await check("wired-upstream", unknown);

    // The WAN lease can expire before the next worker report.
    network.settings.wan_mode = "Dhcp";
    network.uplink = {state:"Bound", address:{address:"192.0.2.2", prefix:24},
      gateway:"192.0.2.1", resolver:"203.0.113.54", expires_at:"107"};
    Object.assign(network.dns.wired, {queries:"1", forwarded:"1", upstream:"Answer", upstream_at:"106"});
    push();
    await check("wired-upstream", en ? "Upstream answered" : "上游已应答");
    tick(107);
    await check("wired-upstream", en ? "No upstream server" : "无上游服务器");
    await check("wired-local", ready);
    await check("wired-forwarded", "1");
    assert.equal(await page.locator("#wan-resolver").textContent(), "—");
    delete network.dns;
    push();
    await page.locator("#dns").waitFor({state:"hidden"});
  });
});

test("scoped service reviews expire on a gap and never replay a lost result", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page, network, push, interrupt, resume} = await dashboard(t, browser, lang);
    await page.setViewportSize({width:320,height:844});
    const submitted = [];
    await page.route("**/api/v1/service/manager", route => route.fulfill({status:503}));
    await page.route("**/api/v1/service/network", route => route.fulfill({status:503}));
    await page.route("**/api/v1/service/restart", route => {
      if (route.request().method() === "GET") {
        return route.fulfill({json:{owner:"controller-1","lan-dnsd":"7","lan-dhcpd":null,httpd:null,ntpd:null}});
      }
      submitted.push(route.request().postDataJSON());
      return route.abort();
    });
    await page.locator("#diagnostics summary").click();
    const refresh = page.locator("#service-restart-refresh");
    const confirm = page.locator("#service-restart-confirm");
    async function review() {
      await refresh.click();
      await page.locator("#service-restart-dns:enabled").click();
      assert(await page.locator("#service-restart-dhcp").isDisabled());
      assert(await page.locator("#service-restart-cancel").evaluate(el => el === document.activeElement));
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    }
    await review();
    interrupt();
    await page.locator("#status[data-state=stale]").waitFor();
    assert(await confirm.isDisabled());
    assert(await refresh.isDisabled());
    resume();
    await review();
    await confirm.click();
    await page.locator("#service-restart-feedback").filter({hasText:lang === "en" ? /unknown/ : /无法确认/}).waitFor();
    network.controller = "Stale";
    push();
    await page.locator("#service-restart-refresh:disabled").waitFor();
    network.controller = "Current";
    // A controller recovery requires a complete snapshot.
    await resume();
    await page.locator("#service-restart-refresh:enabled").waitFor();
    assert(await confirm.isDisabled());
    assert.deepEqual(submitted, [{owner:"controller-1",target:"lan-dnsd",epoch:"7"}]);
  });
});

test("HTTPS recovery queries one operation while NTP uses the reviewed epoch", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page, interrupt, resume} = await dashboard(t, browser, lang);
    await page.setViewportSize({width:320,height:844});
    const snapshot = {owner:"controller-1",httpd:"4",ntpd:"6","lan-dnsd":null,"lan-dhcpd":null};
    const writes = [], queries = [];
    const done = {status:202,headers:{"X-OpenLepus-Code":"service_restart_done"},
      body:lang === "en" ? "Service restarted." : "服务已重启"};
    await page.route("**/api/v1/service/manager", route => route.fulfill({status:503}));
    await page.route("**/api/v1/service/network", route => route.fulfill({status:503}));
    await page.route("**/api/v1/service/restart", async route => {
      if (route.request().method() === "GET") return route.fulfill({json:snapshot});
      writes.push(route.request().postDataJSON());
      if (writes.at(-1).target === "ntpd") return route.fulfill(done);
      await interrupt();
      return route.abort();
    });
    await page.route("**/api/v1/service/restart/result", async route => {
      queries.push(route.request().postDataJSON());
      await resume();
      return route.fulfill(done);
    });
    await page.locator("#diagnostics summary").click();
    for (const role of ["ntp","https"]) {
      await page.locator("#service-restart-refresh").click();
      await page.locator("#service-restart-" + role + ":enabled").click();
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      await page.locator("#service-restart-confirm").click();
      await page.locator("#service-restart-feedback").filter({hasText:done.body}).waitFor();
    }
    assert.match(writes[1].operation, /^[0-9a-f-]{36}$/);
    assert.deepEqual(writes, [
      {owner:snapshot.owner,target:"ntpd",epoch:"6"},
      {owner:snapshot.owner,target:"httpd",epoch:"4",operation:writes[1].operation},
    ]);
    assert.deepEqual(queries,[writes[1]]);
  });
});

for (const role of ["manager","network"]) test(role + " recovery checks the original result and never resends the command", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page, interrupt, resume} = await dashboard(t, browser, lang);
    await page.setViewportSize({width:320,height:844});
    const intent = {owner:"boot-1",operation:"review-1",target:role,epoch:"9"};
    const writes = [], queries = [];
    await page.route("**/api/v1/service/restart", route => route.fulfill({status:503}));
    const other = role === "manager" ? "network" : "manager";
    await page.route("**/api/v1/service/" + other, route => route.fulfill({status:503}));
    await page.route("**/api/v1/service/" + role, async route => {
      if (route.request().method() === "GET") return route.fulfill({json:intent});
      writes.push(route.request().postDataJSON());
      await interrupt();
      return route.abort();
    });
    await page.route("**/api/v1/service/" + role + "/result", async route => {
      queries.push(route.request().postDataJSON());
      if (queries.length === 1) return route.abort();
      await resume();
      return route.fulfill({status:202,headers:{"X-OpenLepus-Code":"service_restart_done"},
        body:lang === "en" ? "Service restarted." : "服务已重启"});
    });
    await page.locator("#diagnostics summary").click();
    await page.locator("#service-restart-refresh").click();
    await page.locator("#service-restart-" + role + ":enabled").click();
    assert(await page.locator("#service-restart-dns").isDisabled());
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await page.locator("#service-restart-confirm").click();
    await page.locator("#service-restart-feedback").filter({hasText:lang === "en" ? /restarted/ : /已重启/}).waitFor();
    assert.deepEqual(writes,[intent]);
    assert.deepEqual(queries,[intent,intent]);
    assert(await page.locator("#service-restart-" + role).isDisabled());
  });
});

test("diagnosis and restart require fresh evidence from the device", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const en = lang === "en";
    const {page, network, tick, push, interrupt, resume} = await dashboard(t, browser, lang);
    const restart = page.locator("#show-restart");
    assert(await restart.isDisabled());
    const session = "e75c80ef-8dd5-4356-956b-9506210a909e";
    network.boot_session = session;
    network.storage = {wired:"ready", wireless:"ready"};
    network.health = [
      {service:"LanDhcpDns", condition:"Ready", at:"99", repairs:"0"},
      {service:"Forwarding", condition:"Ready", at:"83", repairs:"0"},
    ];
    network.evidence.gateway_ping.result = "NoReply";
    network.online = false;
    push();
    const diagnostics = page.locator("#diagnostics");
    const alert = page.locator("#diagnostic-alert");
    await alert.filter({hasText:"WAN"}).waitFor();
    assert.equal(await diagnostics.getAttribute("open"), null);
    await page.locator("#diagnostics summary").click();
    const advice = page.locator("#diagnostic-advice");
    await advice.filter({hasText:en ? /WAN cable/ : /WAN 接线/}).waitFor();
    assert.equal(await page.locator("#age-local_dns").textContent(), en ? "1 s ago" : "1 秒前");
    assert.equal(await page.locator("#check-upstream_dns").textContent(), en ? "Unknown" : "状态未知");
    assert.equal(await page.locator("#age-upstream_dns").textContent(), en ? "Time unknown" : "观测时间未知");
    assert.equal(await page.locator("#age-forwarding").textContent(), en ? "17 s ago" : "17 秒前");
    assert(!(await diagnostics.innerText()).includes(session));
    assert(!(await diagnostics.innerText()).includes(network.wireless.ssid));
    assert.match(await diagnostics.innerText(), /Web Rescue/);
    await page.locator("#wifi-toggle").click();
    const draft = page.locator("#wifi-ssid");
    await draft.fill("Unsubmitted");
    network.evidence.gateway_ping.result = "Reply";
    network.online = true;
    push();
    await alert.waitFor({state:"hidden"});
    assert.equal(await advice.textContent(), "");
    assert(await page.locator("#diagnostics[open]").isVisible());
    assert.equal(await draft.inputValue(), "Unsubmitted");
    assert(await draft.evaluate(el => el === document.activeElement));
    tick(106);
    await page.locator("#age-local_dns[data-state=expired]").waitFor();
    assert.equal(await page.locator("#check-forwarding").textContent(), en ? "Ready" : "就绪");
    assert.equal(await advice.textContent(), "");
    network.evidence.sampled_at = "106";
    network.storage.wired = "sync_pending";
    push();
    await advice.filter({hasText:en ? /powered on/ : /保持通电/}).waitFor();
    assert.match(await alert.textContent(), en ? /storage/ : /存储/);
    assert(await restart.isDisabled());
    network.storage.wired = "ready";
    push();
    await alert.waitFor({state:"hidden"});
    await page.locator("#open-system").click();
    assert(await page.locator("#update-editor").evaluate(el => el === document.activeElement));
    assert.equal(new URL(page.url()).hash, "");
    await restart.click();
    const cancel = page.locator("#cancel-restart");
    assert(await cancel.evaluate(el => el === document.activeElement));
    for (const width of [320, 390, 800, 1240]) for (const colorScheme of ["dark","light"]) {
      await page.setViewportSize({width,height:844});
      await page.emulateMedia({colorScheme});
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    }
    await cancel.click();
    assert(await restart.evaluate(el => el === document.activeElement));
    await restart.click();
    push({"system.maintenance":["Writing",{percent:17}]});
    await page.locator("#restart-form").waitFor({state:"hidden"});
    assert(await restart.isDisabled());
    push({"system.maintenance":"Idle"});
    await restart.click();
    const denied = en ? "Another operation is in progress." : "有操作正在进行";
    await page.route("**/api/v1/restart", route => route.fulfill({
      status:409, headers:{"X-OpenLepus-Code":"busy"}, body:denied,
    }), {times:1});
    await page.locator("#do-restart").click();
    await page.locator("#restart-result[data-state=rejected]").filter({hasText:denied}).waitFor();
    await restart.click();
    const requests = [];
    let release;
    const sent = new Promise(resolve => { release = resolve; });
    await page.route("**/api/v1/restart", async route => {
      requests.push(route.request().postDataJSON());
      await sent;
      return route.abort();
    }, {times:1});
    await page.locator("#do-restart").click();
    await page.locator("#restart-result[data-state=submitting]").waitFor();
    assert(await restart.isDisabled());
    release();
    const pending = page.locator("#restart-result[data-state=waiting]");
    await pending.waitFor();
    interrupt();
    await page.locator("#status[data-state=stale]").waitFor();
    assert.equal(await page.locator("#check-forwarding").textContent(), en ? "Unknown" : "状态未知");
    resume();
    await page.locator("#status[data-state=fresh]").waitFor();
    assert(await pending.isVisible(), "a new manager connection is not a reboot");
    assert(await restart.isDisabled());
    network.controller = "Stale";
    network.boot_session = "36d86158-a9a1-427a-b8b5-165c44722200";
    push();
    await page.locator("#controller[data-state=stale]").waitFor();
    assert(await pending.isVisible());
    network.controller = "Current";
    resume();
    await page.locator("#restart-result[data-state=observed]").waitFor();
    assert(await restart.isEnabled());
    assert(await page.locator("#diagnostics[open]").isVisible());
    assert.equal(await draft.inputValue(), "Unsubmitted");
    assert.deepEqual(requests, [{restart:session}]);
    // A new controller observation can precede a second relay interruption.
    // Keep the confirmed boot distinct from current connection health.
    interrupt();
    await page.locator('#status[data-state="stale"]').waitFor({state:"attached"});
    const observed = page.locator("#restart-result[data-state=observed]");
    assert(await observed.isVisible());
    assert(await restart.isDisabled());
    resume();
    await page.locator('#status[data-state="fresh"]').waitFor({state:"attached"});
    assert(await observed.isVisible());
    assert.deepEqual(requests, [{restart:session}]);
    network.boot_session = session;
    resume();
    await page.locator("#restart-result[data-state=new-boot]").waitFor();
    assert.match(await page.locator("#restart-result").textContent(), en ? /New boot/ : /新的系统启动/);
    await page.clock.install();
    await page.route("**/api/v1/restart", route => route.fulfill({
      status:202, headers:{"X-OpenLepus-Code":"restarting"}, body:"accepted",
    }), {times:1});
    await restart.click();
    await page.locator("#do-restart").click();
    await pending.waitFor();
    await page.clock.fastForward(181000);
    await page.locator("#restart-result[data-state=unknown]").waitFor();
    assert.deepEqual(requests, [{restart:session}]);
  });
});

test("reset confirmation keeps a keyboard path back without submitting a draft", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page, network, push, interrupt, resume} = await dashboard(t, browser, lang);
    network.boot_session = "e75c80ef-8dd5-4356-956b-9506210a909e";
    network.storage = {wired:"ready", wireless:"ready"};
    await push();
    await page.locator("#update-toggle").press("Enter");
    const show = page.locator("#show-reset");
    const input = page.locator("#reset-text");
    const cancel = page.locator("#cancel-reset");
    const requests = [];
    await page.route("**/api/v1/reset", route => {
      requests.push(route.request().postData());
      return route.abort();
    });
    for (const width of [320,390,800,1280]) for (const colorScheme of ["dark","light"]) {
      await page.setViewportSize({width,height:844});
      await page.emulateMedia({colorScheme});
      await show.press("Enter");
      assert(await input.evaluate(el => el === document.activeElement));
      await input.fill("RES");
      const y = await page.evaluate(() => scrollY);
      await push({"system.uptime":"101"});
      await interrupt();
      await page.locator("#status[data-state=stale]").waitFor();
      assert(await page.locator("#do-reset").isDisabled());
      await resume();
      await page.locator("#status[data-state=fresh]").waitFor();
      assert.equal(await input.inputValue(), "RES");
      assert(await input.evaluate(el => el === document.activeElement));
      assert.equal(await page.evaluate(() => scrollY), y);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      assert(await input.evaluate(el => el.offsetHeight >= 44));
      await cancel.press("Enter");
      await page.locator("#reset-form").waitFor({state:"hidden"});
      assert(await show.evaluate(el => el === document.activeElement));
      assert.equal(await input.inputValue(), "");
    }
    assert.deepEqual(requests, [], "opening, editing, reconnecting and cancelling never reset the device");
  });
});

test("kernel network tables use one bounded snapshot and clear stale rows", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page} = await dashboard(t, browser, lang);
    const en = lang === "en";
    await page.setViewportSize({width:320,height:844});
    const rows = page.locator("#table-rows");
    const status = page.locator("#table-status");
    const next = page.locator("#table-next");
    const previous = page.locator("#table-previous");
    let requests = 0;
    const results = {
      links:{table:"Links", rows:Array.from({length:33}, (_,i) =>
        ["Link",{index:i+1,name:i ? "eth"+i : "<b>lo</b>",flags:1}])},
      addresses:{table:"Addresses", rows:[["Address",{index:2,family:10,address:"2001:db8::1",prefix:64,scope:0}]]},
      routes:{table:"Routes",rows:[["Route",{family:2,prefix:0,gateway:"192.0.2.1",table:88,kind:1}]]},
      neighbors:{table:"Neighbors",rows:[]},
    };
    await page.route("**/api/v1/network/*", route => {
      requests++;
      const json = results[new URL(route.request().url()).pathname.split("/").at(-1)];
      return route.fulfill(json ? {json} : {status:503,body:""});
    });
    await page.locator("#diagnostics summary").click();
    assert.equal(requests, 0);
    const links = page.locator("#table-links");
    assert.equal(await links.innerText(), en ? "Interfaces" : "网络接口");
    assert((await links.boundingBox()).height >= 44);
    await links.click();
    await status.filter({hasText:"1–32 / 33"}).waitFor();
    assert.equal(await rows.locator("tbody tr").count(), 32);
    assert.equal(await rows.locator("b").count(), 0);
    assert.equal(await rows.locator("tbody tr").first().locator("td").nth(1).textContent(), "<b>lo</b>");
    const offset = await rows.evaluate(region => {
      window.firstRow = region.querySelector("tbody tr");
      region.scrollTop = 60;
      return region.scrollTop;
    });
    assert(offset > 0);
    await page.locator("#language").click();
    assert.equal(await rows.locator("table").getAttribute("aria-label"), en ? "网络接口" : "Interfaces");
    assert(await rows.evaluate(region => window.firstRow === region.querySelector("tbody tr")));
    assert.equal(await rows.evaluate(region => region.scrollTop), offset);
    await page.locator("#language").click();
    assert.equal(requests, 1);
    await next.click();
    await rows.filter({hasText:"eth32"}).waitFor();
    assert.equal(await rows.locator("tbody tr").count(),1);
    assert(await next.isDisabled());
    await previous.click();
    assert.equal(requests, 1);
    await page.locator("#table-addresses").click();
    await rows.filter({hasText:"2001:db8::1/64"}).waitFor();
    assert(!await next.isVisible());
    await page.locator("#table-routes").click();
    await rows.filter({hasText:"192.0.2.1"}).waitFor();
    assert.equal(await rows.locator("td").first().textContent(), "88");
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    assert(await rows.evaluate(el => el.scrollWidth > el.clientWidth &&
      [...el.querySelectorAll("td,th")].every(cell => getComputedStyle(cell).whiteSpace === "nowrap")));
    await page.locator("#table-neighbors").click();
    await status.filter({hasText:en ? "No entries" : "没有条目"}).waitFor();
    for (const bad of [null, results.routes, {table:"Links",rows:results.routes.rows}]) {
      await links.click();
      await rows.filter({hasText:"eth1"}).waitFor();
      const good = results.links;
      results.links = bad;
      await links.click();
      await status.filter({hasText:en ? "Reading unavailable" : "暂时无法读取"}).waitFor();
      assert.equal(await rows.textContent(), "");
      results.links = good;
    }
  });
});

test("a live connection can carry stale controller readings", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN", "en"]) {
    await t.test(lang + " distinguishes stale local checks from a stale controller", async t => {
      const {page, network, tick, push, resume} = await dashboard(t, browser, lang);
      const warning = page.locator("#service-health");
      network.health = [{service:"LanDhcpDns", condition:"Ready", at:"100", repairs:"0"}];
      tick(105);
      await page.locator("#wan-link[data-state=up]").waitFor();
      assert.equal(await warning.textContent(), "");
      tick(106);
      await warning.filter({hasText:lang === "en" ? /last check for Wired DHCP and DNS is stale/ : /有线 DHCP 和 DNS 的检查结果已过期/}).waitFor();
      assert(await page.locator("#apply").isEnabled());
      assert(await page.locator("#controller").isHidden());
      network.controller = "Stale";
      push();
      await page.locator("#controller[data-state=stale]").waitFor();
      assert.equal(await warning.textContent(), "");
      network.controller = "Current";
      network.health[0].at = "106";
      resume();
      // The observation is still ahead of the last network sample.
      await warning.filter({hasText:lang === "en" ? /Could not check/ : /暂时无法确认/}).waitFor();
      network.evidence.sampled_at = "106";
      push();
      await page.locator("#apply:enabled").waitFor({state:"attached"});
      await warning.filter({hasText:/^$/}).waitFor({state:"attached"});
    });
    await t.test(lang + " recovers a trial first seen while the controller was unavailable", async t => {
      const {page, network, tick, resume} = await dashboard(t, browser, lang);
      network.controller = "Stale";
      network.deadline = 105;
      network.wireless.deadline = 106;
      tick(102);
      await page.locator("#controller[data-state=stale]").waitFor();
      const waiting = lang === "en" ? /Waiting for the controller/ : /等待控制器/;
      const readResults = () => page.locator("#result,#wifi-result").allTextContents();
      for (const message of await readResults()) assert.match(message, waiting);
      tick(107);
      await page.locator("#wifi-remaining").filter({hasText:/^0 /}).waitFor();
      network.controller = "Current";
      network.deadline = 0;
      network.wireless.deadline = 0;
      resume();
      await page.locator("#apply:enabled").waitFor();
      await page.locator("#wifi-apply:enabled").waitFor();
      const ended = lang === "en" ? "Trial ended." : "试用已结束。";
      assert.deepEqual(await readResults(), [ended, ended]);

      // A later trial with an observed baseline can distinguish a save
      // from a rollback. The radio supplies its own outcome.
      for (const save of [false, true]) {
        const first = network.settings.first;
        network.settings.first = "10.42.0.120";
        network.trial_id = save ? "00000000-0000-4000-8000-000000000003" : "00000000-0000-4000-8000-000000000001";
        network.wireless.trial_id = save ? "00000000-0000-4000-8000-000000000004" : "00000000-0000-4000-8000-000000000002";
        network.deadline = save ? 127 : 117;
        network.wireless.deadline = network.deadline;
        network.wireless.notice = "";
        tick(save ? 120 : 110);
        await page.locator("#confirm:enabled").waitFor();
        if (!save) network.settings.first = first;
        network.deadline = network.wireless.deadline = 0;
        delete network.trial_id;
        delete network.wireless.trial_id;
        network.wireless.notice = save ? "wifi_saved" : "wifi_restored";
        tick(save ? 121 : 117);
        await page.locator("#apply:enabled").waitFor();
        assert.equal(await page.locator("#result").textContent(), save
          ? (lang === "en" ? "Settings saved." : "设置已保存")
          : (lang === "en" ? "Previous settings restored." : "已恢复原设置"));
        assert.equal(await page.locator("#wifi-result").textContent(), save
          ? (lang === "en" ? "Wireless settings saved." : "无线设置已保存")
          : (lang === "en" ? "Previous wireless settings restored." : "已恢复原无线设置"));
      }
    });
    await t.test(lang, {timeout:20000}, async t => {
      const {page, network, push, tick, interrupt, resume, refresh} = await dashboard(t, browser, lang);
      const warning = page.locator("#controller");
      const draft = page.locator("#wifi-ssid");
      const plot = page.locator("#traffic-plot");
      const remaining = page.locator("#wired-remaining");
      network.online = false;
      network.evidence.gateway_ping.result = "NoReply";
      tick(101);
      await page.locator("#wan-link[data-state=down]").waitFor();
      assert(await warning.isHidden());
      assert(await page.locator("#apply").isEnabled());
      network.online = true;
      network.evidence.gateway_ping.result = "Reply";
      network.deadline = 108;
      // A deadline without a trial ID cannot authorize a save.
      push();
      await remaining.filter({hasText:/^7 /}).waitFor();
      assert(await page.locator("#confirm").isDisabled());
      network.trial_id = "00000000-0000-4000-8000-000000000005";
      tick(102);
      await page.locator("#confirm:enabled").waitFor();
      await plot.press("Home");
      await page.locator("#wifi-toggle").click();
      const password = page.locator("#wifi-password");
      await password.fill("temporary draft");
      await draft.fill("Draft");
      const position = await draft.evaluate(el => el.getBoundingClientRect().top);
      network.controller = "Stale";
      network.wireless.ssid = "Unverified";
      tick(103);
      await page.locator("#controller[data-state=stale]").waitFor();
      assert.equal(await warning.getAttribute("role"), "status");
      assert.match(await warning.textContent(), lang === "en" ? /controller not responding/ : /网络控制器未响应/);
      assert.equal(await page.locator("#status").getAttribute("data-state"), "fresh");
      assert(await page.locator("#live").isVisible());
      assert.equal(await page.locator("#wan-link").getAttribute("data-state"), "unknown");
      assert.equal(await page.locator("#wifi-state").getAttribute("data-state"), "unknown");
      assert.equal(await page.locator("#wan-ip").textContent(), "192.0.2.2/24");
      assert.equal(await page.locator("#wifi-name").textContent(), "Example");
      assert(await remaining.isVisible());
      assert.match(await remaining.textContent(), /^5 /);
      assert.match(await page.locator("#result").textContent(), lang === "en" ? /Waiting for the controller/ : /等待控制器/);
      for (const id of ["apply","confirm","wifi-apply","wifi-confirm","install","bundle","show-reset","do-reset","accept"]) {
        assert(await page.locator("#"+id).isDisabled(), id);
      }
      assert(await draft.evaluate(el => el === document.activeElement));
      assert.equal(await draft.inputValue(), "Draft");
      assert.equal(await password.inputValue(), "temporary draft");
      assert.equal(await draft.evaluate(el => el.getBoundingClientRect().top), position);
      assert.equal(await page.locator("#download-rate").textContent(), "1.00");
      await plot.press("Escape");
      assert.equal(await page.locator("#download-rate").textContent(), "3.00");
      interrupt();
      await page.locator("#status[data-state=stale]").waitFor();
      assert(await warning.isHidden());
      resume();
      await warning.waitFor();
      assert(await page.locator("#confirm").isDisabled());
      delete network.controller; // a snapshot from an older manager
      network.wireless.ssid = "Example";
      tick(104);
      await page.locator("#controller[data-state=unknown]").waitFor();
      assert.match(await warning.textContent(), lang === "en" ? /status unknown/ : /无法确认/);
      assert(await page.locator("#confirm").isDisabled());
      network.controller = "Current";
      push(); // A partial recovery cannot authorize confirmation with an old clock.
      await refresh;
      assert(await page.locator("#confirm").isDisabled());
      resume();
      await page.locator("#confirm:enabled").waitFor();
      assert(await warning.isHidden());
      assert.match(await remaining.textContent(), /^4 /);
      assert.equal(await draft.inputValue(), "Draft");
      assert.equal(await password.inputValue(), "temporary draft");
      assert.equal(await page.locator("#wan-link").getAttribute("data-state"), "up");
      network.controller = "Stale";
      tick(108);
      await page.locator("#controller[data-state=stale]").waitFor();
      assert.match(await remaining.textContent(), /^0 /);
      network.controller = "Current";
      resume();
      await warning.waitFor({state:"hidden"});
      assert(await page.locator("#confirm").isDisabled());
      assert(await page.locator("#apply").isDisabled());
      network.deadline = 0;
      delete network.trial_id;
      push();
      await page.locator("#apply:enabled").waitFor();
      assert(await remaining.isHidden());
      assert.equal(await page.locator("#result").textContent(), lang === "en" ? "Trial ended." : "试用已结束。");
      network.trial = true;
      push({"system.uptime":"40"});
      await page.locator("#accept:enabled").waitFor();
      network.controller = "Stale";
      push();
      await warning.waitFor();
      assert(await page.locator("#accept").isDisabled());
      for (const theme of ["dark","light"]) {
        await page.emulateMedia({colorScheme:theme});
        await page.locator("html[data-theme="+theme+"]").waitFor();
        for (const width of [320,390,800,1280]) {
          await page.setViewportSize({width,height:844});
          assert(await warning.evaluate(el => document.documentElement.scrollWidth <= innerWidth &&
            el.getBoundingClientRect().bottom <= innerHeight && el.scrollWidth <= el.clientWidth));
        }
      }
      network.controller = "Current";
      resume();
      await page.locator("#accept:enabled").waitFor();
    });
  }
  await t.test("expanded status and mixed-direction names in both themes", async t => {
    const {page, network, tick} = await dashboard(t, browser, "en");
    network.wireless.ssid = "منزل-Lab 5G";
    tick(100);
    await page.locator("#wifi-name").filter({hasText:network.wireless.ssid}).waitFor();
    network.controller = "Stale";
    network.leases = [{name:"منزل-Lab 5G",address:"10.42.0.1",mac:"02:00:00:00:01:02",expires:"500"}];
    tick(101);
    await page.locator("#controller[data-state=stale]").waitFor();
    for (const theme of ["dark","light"]) {
      await page.emulateMedia({colorScheme:theme});
      await page.locator("html[data-theme="+theme+"]").waitFor();
      for (const width of [320,390,800,1280]) {
        await page.setViewportSize({width,height:844});
        for (const dir of ["ltr","rtl"]) {
          const fits = await page.evaluate(dir => {
            document.documentElement.dir = dir;
            const status = document.getElementById("controller");
            for (const label of document.querySelectorAll("#controller,#internet,#gateway-when,#wifi-when,#lease-when")) {
              if (label.dataset.expanded) continue;
              label.textContent = (label.textContent + " ").repeat(2);
              label.dataset.expanded = "yes";
            }
            const selection = getSelection();
            const read = selector => {
              selection.selectAllChildren(document.querySelector(selector));
              return selection.toString();
            };
            const rect = status.getBoundingClientRect();
            return document.documentElement.scrollWidth <= innerWidth &&
              rect.left >= 0 && rect.right <= innerWidth && rect.bottom <= innerHeight &&
              document.querySelector("#wan-ip").getBoundingClientRect().top ===
                document.querySelector("#lan-ip").getBoundingClientRect().top &&
              read("#gateway-target") === "192.0.2.1" && read("#wifi-name") === "منزل-Lab 5G" &&
              read("#lan-ip") === "10.42.0.1/24" && read("#leases li :nth-child(2)") === "10.42.0.1";
          }, dir);
          assert(fits, theme + " " + dir + " " + width);
        }
      }
    }
  });
});

test("phone layout, live inspection, trials and independent drafts", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  await t.test("a vertical gesture on the plot scrolls without pausing", async t => {
    const {page, tick} = await dashboard(t, browser, "zh-CN");
    tick(101);
    tick(102);
    const plot = page.locator("#traffic-plot[data-points='2']");
    const box = await plot.boundingBox();
    const x = box.x + box.width / 2;
    const y = box.y + box.height * 0.8;
    const touch = await page.context().newCDPSession(page);
    await touch.send("Input.dispatchTouchEvent", {type:"touchStart", touchPoints:[{x,y}]});
    for (let distance = 12; distance <= 108; distance += 12)
      await touch.send("Input.dispatchTouchEvent", {
        type:"touchMove", touchPoints:[{x,y:y-distance}],
      });
    await touch.send("Input.dispatchTouchEvent", {type:"touchEnd", touchPoints:[]});
    await page.waitForFunction(() => scrollY > 40);
    assert.notEqual(await page.locator("#traffic-pause").getAttribute("data-state"), "held");
  });
  for (const lang of ["zh-CN", "en"]) {
    await t.test(lang, {timeout:20000}, async t => {
      // Browser receipt time is independent of device uptime and trial deadlines.
      const fixedTime = Date.parse("2026-01-01T08:20:59+08:00");
      const {page, network, topics, push, tick, memoryRemoved, interrupt, resume} =
        await dashboard(t, browser, lang, {fixedTime});
      const en = lang === "en";
      const plot = page.getByRole("slider", {
        name:en ? "Inspect traffic samples" : "查看流量采样", exact:true,
      });
      const when = page.locator("#traffic-when");
      const readout = async (time, value) => {
        const reading = en ? `Download ${value} Mbit/s · Upload 0 bit/s` :
          `下载 ${value} Mbit/s · 上传 0 bit/s`;
        assert.equal(await plot.getAttribute("aria-valuetext"), time + " · " + reading);
      };
      const rate = page.locator("#download-rate");
      assert.equal(await rate.textContent(), "—");
      assert(await page.locator("#traffic-pause").isDisabled());
      network.leases = Array.from({length:6}, (_, i) => ({
        name:i ? "device-" + i : "<office>" + "x".repeat(48),
        address:"10.42.0." + (110+i), mac:"02:00:00:00:00:0" + i, expires:"4700",
      }));
      tick(101);
      await page.locator("#traffic-plot[data-points='1']").waitFor();
      await page.clock.setFixedTime(fixedTime + 1000);
      tick(102);
      await page.locator("#traffic-plot[data-points='2']").waitFor();
      await readout("08:21:00", "2.00");
      assert.equal(await when.textContent(), en ? "Now" : "现在");
      assert.equal(await rate.textContent(), "2.00");
      assert.equal(await page.locator("#upload-rate").textContent(), "0");
      assert.equal(await page.locator("#leases li:visible").count(), 3);
      assert.equal(await page.locator("#leases office").count(), 0);
      await page.locator("#lease-toggle").tap();
      assert.equal(await page.locator("#leases li:visible").count(), 6);
      await page.locator("#lease-toggle").tap();
      for (const width of [320, 375, 390, 550, 800, 801, 1024, 1280]) {
        await page.setViewportSize({width,height:844});
        const ok = await page.evaluate(() => {
          const rect = id => document.getElementById(id).getBoundingClientRect();
          return document.documentElement.scrollWidth <= innerWidth &&
            rect("wan-ip").top === rect("lan-ip").top &&
            (innerWidth > 800 || (rect("traffic-plot").left <= 16 &&
              rect("leases").left === rect("traffic-plot").left)) &&
            ["theme","language","wifi-toggle","traffic-pause"].every(id =>
              rect(id).height >= 44 && rect(id).width >= 44);
        });
        assert(ok, "Layout at " + width + "px");
      }
      await page.setViewportSize({width:390,height:844});
      await page.emulateMedia({colorScheme:"dark"});
      await page.locator("html[data-theme=dark]").waitFor();
      await page.emulateMedia({colorScheme:"light"});
      await page.locator("html[data-theme=light]").waitFor();
      await page.locator("#theme").tap();
      await page.emulateMedia({colorScheme:"dark"});
      await page.emulateMedia({colorScheme:"light"});
      assert.equal(await page.locator("html").getAttribute("data-theme"), "dark");
      await plot.tap({position:{x:1,y:30}});
      assert.equal(await rate.textContent(), "1.00");
      await readout("08:20:59", "1.00");
      assert.equal(await when.textContent(), en ? "Paused · 08:20:59" : "已暂停 · 08:20:59");
      const frozen = await page.locator("#download-line").getAttribute("d");
      const disclosure = (button, section) => page.getByRole("button", {
        name:button + " " + section, exact:true,
      });
      const wireless = lang === "en" ? "Wireless" : "无线网络";
      await disclosure(lang === "en" ? "Settings" : "设置", wireless).tap();
      assert(await disclosure(lang === "en" ? "Collapse" : "收起", wireless).isVisible());
      const draft = page.locator("#wifi-ssid");
      assert(await draft.evaluate(input => input.getBoundingClientRect().bottom <= innerHeight));
      await draft.fill("Unsubmitted");
      const cell = await page.locator("#leases strong").first().elementHandle();
      network.deadline = 130;
      network.trial_id = "00000000-0000-4000-8000-000000000006";
      await page.clock.setFixedTime(fixedTime + 2000);
      tick(103);
      await page.locator("#wired-review").waitFor();
      assert.match(await page.locator("#wired-remaining").textContent(), /^27 /);
      assert.equal(await draft.inputValue(), "Unsubmitted");
      assert(await draft.evaluate(input => document.activeElement === input));
      assert(await cell.evaluate(node => node.isConnected));
      assert.equal(await rate.textContent(), "1.00");
      await readout("08:20:59", "1.00");
      assert.equal(await page.locator("#download-line").getAttribute("d"), frozen);
      await plot.press("End");
      assert.equal(await rate.textContent(), "2.00");
      await plot.press("Escape");
      assert.equal(await rate.textContent(), "3.00");
      await readout("08:21:01", "3.00");
      await page.locator("#wired-review").click();
      assert(await page.locator("#confirm").evaluate(input =>
        document.activeElement === input && input.getBoundingClientRect().top >=
          document.getElementById("status").getBoundingClientRect().bottom));
      network.deadline = 0;
      delete network.trial_id;
      push();
      await page.locator("#wired-review").waitFor({state:"hidden"});
      await page.locator("#resources summary").tap();
      await page.locator("#total[data-bytes]").waitFor();
      assert(topics.has("system.memory"));
      await page.locator("#resources summary").tap();
      await memoryRemoved;
      await page.locator("#wifi-ssid").focus();
      assert(!topics.has("system.memory"));
      assert.equal(await plot.getAttribute("data-points"), "3");
      push({"system.maintenance":["Writing",{percent:35}]});
      await page.locator("#write-progress").waitFor();
      assert(await page.locator("#wifi-apply").isDisabled());
      assert(await page.locator("#write-progress").evaluate(p =>
        p.value === 0.35 && p.getBoundingClientRect().top >= 0 &&
          p.getBoundingClientRect().bottom <= innerHeight));
      assert.equal(await draft.inputValue(), "Unsubmitted");
      assert.equal(await plot.getAttribute("data-points"), "3");
      // Inspecting a held sample and reopening the same snapshot should
      // neither join the gap nor disturb an in-progress edit.
      await plot.press("Home");
      const updated = await page.locator("#updated").textContent();
      interrupt();
      await page.locator("#status[data-state=stale]").waitFor();
      assert.equal(await page.locator("#updated").textContent(), updated);
      assert(await page.locator("#live").isHidden());
      assert(await page.locator("#write-progress").isHidden());
      assert(await page.locator("#wifi-apply").isDisabled());
      assert.equal(await rate.textContent(), "1.00");
      await plot.press("Escape");
      assert.equal(await rate.textContent(), "3.00");
      assert.equal(await when.textContent(), en ? "Last reading" : "上次观测");
      await draft.focus();
      resume();
      await page.locator("#write-progress").waitFor();
      tick(104);
      await page.locator("#traffic-plot[data-points='4']").waitFor();
      assert.equal(await rate.textContent(), "4.00");
      for (const id of ["download-line", "upload-line", "download-area", "upload-area"]) {
        const path = await page.locator("#" + id).getAttribute("d");
        assert.equal(path.match(/M/g).length, 2, id);
      }
      push({"system.maintenance":"Idle"});
      await page.locator("#wifi-apply:enabled").waitFor();
      assert(await page.locator("#write-progress").isHidden());
      assert.equal(await draft.inputValue(), "Unsubmitted");
      assert(await draft.evaluate(input => document.activeElement === input));
    });
  }
});

test("a trial opening its own editor waits for the history selection before confirmation", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const locale of ["en", "zh-CN"]) {
    const {page, network, push} = await dashboard(t, browser, locale);
    await page.evaluate(() => {
      const original = window.fetch;
      window.fetch = async (...args) => {
        const response = await original(...args);
        if (args[0] === "/api/v1/events")
          await new Promise(resolve => window.releaseHistory = resolve);
        return response;
      };
    });
    network.trial_id = "00000000-0000-4000-8000-000000000007";
    network.deadline = 130;
    await push();
    await page.waitForFunction(() => !!window.releaseHistory);
    assert(await page.locator("#confirm").isDisabled());
    assert.equal(await page.locator("#status").getAttribute("data-state"), "stale");
    await page.evaluate(() => window.releaseHistory());
    const posts = [];
    await page.route("**/api/v1/confirm", route => {
      posts.push(route.request().postDataJSON());
      return route.fulfill({status:202, headers:{"X-OpenLepus-Code":"saving"}, body:"saving"});
    });
    const [reply] = await Promise.all([
      page.waitForResponse(r => r.url().endsWith("/api/v1/confirm")),
      page.locator("#confirm:enabled").click(),
    ]);
    assert.equal(reply.status(), 202);
    assert.deepEqual(posts, [{trial_id:network.trial_id, deadline:network.deadline}]);
  }
});

test("reselection cannot extend write permission before a new snapshot", {timeout:20000}, async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  const {page} = await dashboard(t, browser, "en");
  await page.clock.install();
  const apply = page.locator("#apply");
  assert(await apply.isEnabled());
  await page.evaluate(() => {
    const original = window.fetch;
    window.selections = [];
    window.fetch = async (...args) => {
      const response = await original(...args);
      if (args[0] === "/api/v1/events")
        await new Promise(resolve => window.selections.push(resolve));
      return response;
    };
  });
  for (let i = 1; i <= 6; i++) {
    await page.locator("#resources summary").click();
    await page.waitForFunction(n => window.selections.length === n, i);
    assert(await apply.isDisabled());
    await page.clock.fastForward(900);
  }
  await page.evaluate(() => window.selections.slice(0, -1).forEach(release => release()));
  assert.equal(await page.locator("#status").getAttribute("data-state"), "stale");
  assert(await apply.isDisabled());
  await page.evaluate(() => window.selections.at(-1)());
  await page.locator("#apply:enabled").waitFor({state:"attached"});
  assert.equal(await page.locator("#status").getAttribute("data-state"), "fresh");
});

test("explicit network probes preserve drafts and distinguish outcomes without replay", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page, interrupt, resume} = await dashboard(t, browser, lang);
    const en = lang === "en";
    const output = page.locator("#probe-output");
    const status = page.locator("#probe-status");
    const target = page.locator("#probe-target");
    const echo = page.locator("#probe-echo");
    let count = 0, request, held;
    let outcome = ["EchoReply", "12"];
    await page.route("**/api/v1/diagnostics/probe", async route => {
      count++;
      assert.equal(route.request().method(), "POST");
      request = route.request().postDataJSON();
      if (held) await held;
      await route.fulfill({json:{request, outcome}});
    });
    await page.locator("#diagnostics summary").click();
    for (const width of [320,390,800,1280]) for (const colorScheme of ["dark","light"]) {
      await page.setViewportSize({width,height:844});
      await page.emulateMedia({colorScheme});
      assert(await echo.evaluate(button => button.offsetHeight >= 44 &&
        document.documentElement.scrollWidth <= innerWidth));
      const controls = await page.locator(".network-probe button").evaluateAll(buttons =>
        buttons.map(button => {
          const {left,right,top,bottom,width,height} = button.getBoundingClientRect();
          return {left,right,top,bottom,width,height};
        }));
      assert(controls.every(rect => rect.width >= 44 && rect.height >= 44 &&
        rect.left >= 0 && rect.right <= width), "probe actions retain their touch targets");
      for (let i = 1; i < controls.length; i++) {
        const previous = controls[i - 1], current = controls[i];
        assert(current.left - previous.right >= 8 || current.top - previous.bottom >= 8,
          "separate adjacent probe actions at " + lang + " " + width + " " + colorScheme);
      }
    }
    await page.setViewportSize({width:320,height:844});
    await target.fill("example.com");
    await echo.click();
    await status.filter({hasText:en ? "Check the address" : "请检查地址"}).waitFor();
    assert.equal(count, 0, "invalid echo target never leaves the browser");
    await target.fill("192.0.2.1");
    await echo.press("Enter");
    await output.filter({hasText:en ? "Reply in 12 ms" : "用时 12 毫秒"}).waitFor();
    assert.deepEqual(request, ["Echo","192.0.2.1"]);
    assert.equal(await target.inputValue(), "192.0.2.1");
    outcome = ["EchoNoReply"];
    await echo.click();
    await output.filter({hasText:en ? "No reply within" : "两秒内没有收到回复"}).waitFor();
    const pending = Promise.withResolvers();
    held = pending.promise;
    outcome = ["Unavailable"];
    await echo.click();
    await page.locator("#probe-a:disabled").waitFor();
    await target.fill("next.example");
    await target.focus();
    pending.resolve();
    await output.filter({hasText:en ? "Probe failed" : "探测执行失败"}).waitFor();
    assert.equal(await target.inputValue(), "next.example");
    assert(await target.evaluate(input => input === document.activeElement));
    assert((await output.textContent()).startsWith("192.0.2.1\n"), "result retains its actual target");
    held = undefined;
    const before = count;
    interrupt();
    resume();
    await page.waitForTimeout(300);
    assert.equal(count, before, "feed reconnection never replays probes");
    outcome = ["DnsAnswer", {resolver:"192.0.2.53",rcode:3,records:[]}];
    await page.locator("#probe-resolver").fill("192.0.2.53");
    await page.locator("#probe-a").click();
    await output.filter({hasText:en ? "DNS response code 3" : "DNS 响应码 3"}).waitFor();
    assert.equal(request[0], "Resolve");
    assert.equal(request[1].name, "next.example");
    assert.equal(request[1].ipv6, false);
    for (const [result, expected] of [
      [["DnsTimeout","192.0.2.53"], en ? "DNS query timed out" : "DNS 查询超时"],
      [["DnsAnswer",{resolver:"192.0.2.53",rcode:0,records:[]}], en ? "No matching DNS records" : "没有对应的 DNS 记录"],
    ]) {
      outcome = result;
      await page.locator("#probe-a").click();
      await output.filter({hasText:expected}).waitFor();
    }
    outcome = ["DnsAnswer", {resolver:"192.0.2.53",rcode:0,records:[{owner:"<host>",kind:["AAAA"],value:"2001:db8::1"}]}];
    await page.locator("#probe-aaaa").click();
    await output.filter({hasText:"<host> AAAA 2001:db8::1"}).waitFor();
    assert.equal(await output.locator("host").count(), 0);
    assert.equal(request[1].ipv6, true);
    await page.unroute("**/api/v1/diagnostics/probe");
    await page.route("**/api/v1/diagnostics/probe", route => route.fulfill({status:503,body:""}));
    await page.locator("#probe-a").click();
    await status.filter({hasText:en ? "Probe failed" : "探测执行失败"}).waitFor();
    assert.equal(await output.textContent(), "", "failed request clears earlier answers");
  });
});

test("listening ports distinguish IPv4-only, empty and unavailable snapshots", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page} = await dashboard(t, browser, lang);
    const en = lang === "en";
    const rows = page.locator("#listener-rows");
    const status = page.locator("#listener-status");
    const refresh = page.locator("#listener-refresh");
    const tcp = {protocol:"tcp",address:"0.0.0.0",port:443};
    const udp = {protocol:"udp6",address:"2001:db8:abcd:abcd:abcd:abcd:abcd:abcd",port:53};
    let result = {json:{ipv6_available:true,sockets:[tcp,...Array(64).fill(udp)]}};
    await page.route("**/api/v1/listeners", route => route.fulfill(result));
    await page.setViewportSize({width:320,height:844});
    await page.locator("#diagnostics summary").click();
    assert((await refresh.boundingBox()).height >= 44);
    await refresh.click();
    await rows.filter({hasText:"TCP\t0.0.0.0:443"}).waitFor();
    assert((await rows.textContent()).includes("UDP6\t["+udp.address+"]:53"));
    assert(await rows.evaluate(el => el.scrollHeight > el.clientHeight &&
      document.documentElement.scrollWidth <= innerWidth));
    for (const failed of [{status:503,body:""}, {json:{ipv6_available:false,sockets:[udp]}}]) {
      result = failed;
      await refresh.click();
      await status.filter({hasText:en ? "Listening ports unavailable" : "监听端口信息暂不可用"}).waitFor();
      assert.equal(await rows.textContent(), "");
    }
    result = {json:{ipv6_available:false,sockets:[]}};
    await refresh.click();
    await status.filter({hasText:en ? "IPv4 only" : "仅显示 IPv4"}).waitFor();
    await rows.filter({hasText:en ? "No listening ports" : "没有监听端口"}).waitFor();
  });
});

test("on-demand process snapshots distinguish missing, empty and failed readings", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page} = await dashboard(t, browser, lang);
    const en = lang === "en";
    const rows = page.locator("#process-rows");
    const status = page.locator("#process-status");
    const refresh = page.locator("#process-refresh");
    const many = Array.from({length:100}, (_, i) => ({
      pid:String(i + 1), parent:"1", state:"S", name:"<worker>", rss_kib:null, role:null,
    }));
    let result = {json:{processes:many}};
    await page.route("**/api/v1/processes", route => route.fulfill(result));
    await page.setViewportSize({width:320,height:844});
    await page.locator("#diagnostics summary").click();
    await refresh.click();
    await rows.filter({hasText:"100\t1\t—\tS\t<worker>\t—"}).waitFor();
    assert(await rows.evaluate(el => el.scrollHeight > el.clientHeight &&
      document.documentElement.scrollWidth <= innerWidth));
    assert.equal(await rows.locator("worker").count(), 0);
    result = {status:503, body:""};
    await refresh.click();
    await status.filter({hasText:en ? "Process information unavailable" : "进程信息暂不可用"}).waitFor();
    assert.equal(await rows.textContent(), "");
    result = {json:{processes:[]}};
    await refresh.click();
    await rows.filter({hasText:en ? "No readable processes" : "没有可读取的进程"}).waitFor();
  });
});

test("filesystem space keeps reserved blocks and absent mounts distinct", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page} = await dashboard(t, browser, lang);
    const en = lang === "en";
    const rows = page.locator("#space-rows");
    const refresh = page.locator("#space-refresh");
    let result = {json:{
      root:{total_bytes:"0",free_bytes:"0",available_bytes:"0"},
      state:{total_bytes:"9007199254740993",free_bytes:"12345",available_bytes:"6789"},
    }};
    await page.route("**/api/v1/filesystems", route => route.fulfill(result));
    await page.locator("#diagnostics summary").click();
    await refresh.click();
    await rows.filter({hasText:"9,007,199,254,740,993 B"}).waitFor();
    const text = await rows.textContent();
    assert(text.includes(en ? "Free 12,345 B" : "空闲 12,345 B"));
    assert(text.includes(en ? "Available to users 6,789 B" : "普通用户可用 6,789 B"));
    assert(text.includes(en ? "/data · Not mounted or unavailable" : "/data · 未挂载或暂不可用"));
    for (const width of [320,390,800,1280]) for (const colorScheme of ["dark","light"]) {
      await page.setViewportSize({width,height:844});
      await page.emulateMedia({colorScheme});
      assert(await refresh.evaluate(el => el.offsetHeight >= 44 &&
        document.documentElement.scrollWidth <= innerWidth));
    }
    result = {status:503,body:""};
    await refresh.click();
    await rows.filter({hasText:en ? "Filesystem information unavailable" : "容量信息暂不可用"}).waitFor();
    assert(!(await rows.textContent()).includes("12,345"));
  });
});

test("an explicit system disk sample never claims a blank disk or authorizes a write", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page} = await dashboard(t, browser, lang);
    await page.setViewportSize({width:320,height:844});
    const en = lang === "en", requests = [];
    // Simulate a device response without Content-Length. The first chunk can
    // look like a valid code even if the complete result is oversized.
    await page.evaluate(() => {
      const fetch = window.fetch.bind(window);
      window.fetch = async (...args) => {
        const response = await fetch(...args);
        if (!response.url.endsWith("/diagnostics/media") || !response.ok) return response;
        const bytes = new Uint8Array(await response.arrayBuffer());
        return new Response(new ReadableStream({
          start(controller) {
            controller.enqueue(bytes.slice(0, 10));
            controller.enqueue(bytes.slice(10));
            controller.close();
          },
        }));
      };
    });
    let reply;
    await page.route("**/api/v1/diagnostics/media", route => {
      requests.push(route.request().method());
      return route.fulfill(reply);
    });
    await page.locator("#update-toggle").click();
    assert.deepEqual(requests, []);
    const button = page.locator("#disk-sample"), result = page.locator("#disk-result");
    for (const [status, body, text] of [
      [200,"recognized",en ? /images unverified/ : /尚未验证镜像/],
      [200,"unverified",en ? /may still contain data/ : /无法确认磁盘为空/],
      [200,"missing",en ? /No system disk/ : /未检测到系统盘/],
      [200,"unsupported",en ? /Unsupported disk layout/ : /不支持的磁盘布局/],
      [200,"unreadable",en ? /Disk read failed/ : /无法读取系统盘/],
      [403,"private",en ? /access denied/ : /无权读取/],
      [200,"blank",en ? /check unavailable/ : /暂时无法/],
      [200,"recognized" + "x".repeat(23),en ? /check unavailable/ : /暂时无法/],
    ]) {
      reply = {status,body,headers:{"Content-Length":String(body.length)}};
      const count = requests.length;
      await button.click();
      await page.locator("#disk-sample:enabled").waitFor();
      assert.match(await result.innerText(), text);
      assert.deepEqual(requests.slice(count), ["GET"]);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    }
  });
});

test("kernel diagnostics show a bounded snapshot in both languages", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["zh-CN","en"]) await t.test(lang, async t => {
    const {page} = await dashboard(t, browser, lang);
    const en = lang === "en";
    const source = page.locator("#proc-source"), read = page.locator("#proc-read");
    const status = page.locator("#proc-status"), output = page.locator("#proc-output");
    const tail = page.locator("#proc-tail");
    const lines = Array.from({length:50}, (_,i) => i + " <entry>" + "x".repeat(100));
    const requests = [];
    let result = {json:["Content",lines.join("\n") + "\n"]};
    await page.route("**/api/v1/diagnostics/proc/*", route => {
      requests.push(route.request().url().split("/").pop());
      return route.fulfill(result);
    });
    await page.setViewportSize({width:320,height:844});
    await page.locator("#diagnostics summary").click();
    assert.equal(await source.locator("option").count(), 8);
    await source.selectOption("memory");
    await read.click();
    await status.filter({hasText:"/proc/meminfo"}).waitFor({timeout:3000});
    assert.equal(await output.textContent(), lines.join("\n") + "\n");
    assert.equal(await output.locator("entry").count(), 0);
    for (const width of [320,390,800,1280]) for (const colorScheme of ["dark","light"]) {
      await page.setViewportSize({width,height:844});
      await page.emulateMedia({colorScheme});
      assert(await output.evaluate(el => el.scrollHeight > el.clientHeight &&
        document.documentElement.scrollWidth <= innerWidth));
      assert(await source.evaluate(el => el.offsetHeight >= 44));
    }
    await tail.check();
    assert.equal(await output.textContent(), lines.slice(-20).join("\n"));
    await tail.uncheck();
    assert.equal(await output.textContent(), lines.join("\n") + "\n");
    assert.deepEqual(requests, ["memory"]);
    await source.selectOption("directory");
    assert.equal(await output.textContent(), "");
    result = {json:["Limited","stat\nuptime"]};
    await read.click();
    await status.filter({hasText:"256"}).waitFor({timeout:3000});
    assert(await tail.isDisabled());
    assert.equal(await output.textContent(), "stat\nuptime");
    for (const [response, expected] of [
      [{json:"Denied"}, en ? "Read access denied" : "设备拒绝读取"],
      [{json:"Missing"}, en ? "Source not found" : "未找到该来源"],
      [{json:"Oversized"}, "64 KiB"],
      [{json:["Content",""]}, en ? "No entries" : "内容为空"],
      [{status:503,body:""}, en ? "Reading unavailable" : "暂时无法读取"],
    ]) {
      result = response;
      await read.click();
      await status.filter({hasText:expected}).waitFor({timeout:3000});
      assert.equal(await output.textContent(), "");
    }
    await source.selectOption("kernel-summary");
    const summary = {levels:[0,0,0,3,1,0,37,0],unknown:1,link_up:5,link_down:2,oom:1,io_errors:0};
    result = {json:["Snapshot", summary]};
    await read.click();
    await status.filter({hasText:"256 KiB"}).waitFor();
    assert.equal(requests.at(-1), "kernel-summary");
    assert(await tail.isDisabled());
    assert((await output.textContent()).includes(en ? "Link up  5" : "链路接通  5"));
    assert((await output.textContent()).includes(en ? "Info  37" : "信息  37"));
    for (const width of [320,390,800,1280]) for (const colorScheme of ["dark","light"]) {
      await page.setViewportSize({width,height:844});
      await page.emulateMedia({colorScheme});
      assert(await output.evaluate(el => document.documentElement.scrollWidth <= innerWidth));
    }
    for (const [json, expected] of [
      ["Denied",en ? "Read access denied" : "设备拒绝读取"],
      ["Empty",en ? "No entries" : "内容为空"],
      [["Content","private kernel text"],en ? "Reading unavailable" : "暂时无法读取"],
      [["Snapshot",{...summary,levels:[3]}],en ? "Reading unavailable" : "暂时无法读取"],
    ]) {
      result = {json};
      await read.click();
      await status.filter({hasText:expected}).waitFor();
      assert.equal(await output.textContent(), "");
      assert(await tail.isDisabled());
    }
  });
});

test("switching matches a fresh dashboard in either language", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  const read = page => page.evaluate(() => {
    const fields = {};
    for (const [i, node] of [...document.querySelectorAll("*")].entries()) {
      const key = (node.id || node.tagName) + "." + i;
      for (const name of ["title", "aria-label", "aria-valuetext", "placeholder", "content"]) {
        if (node.hasAttribute(name)) fields[key + name] = node.getAttribute(name);
      }
      node.childNodes.forEach((child, j) => {
        if (child.nodeType === Node.TEXT_NODE) fields[key + "." + j] = child.data;
      });
    }
    return fields;
  });
  const options = {fixedTime:1761768000000};
  const {page, interrupt} = await dashboard(t, browser, "en", options);
  const {page:zh} = await dashboard(t, browser, "zh-CN", options);
  const initial = await read(page);
  await page.locator("#language").click();
  assert.deepEqual(await read(page), await read(zh));
  await page.locator("#language").click();
  assert.deepEqual(await read(page), initial);
  const file = page.locator("#bundle");
  await file.setInputFiles({name:"<draft>.olst", mimeType:"application/octet-stream", buffer:Buffer.from("test")});
  await page.locator("#language").click();
  assert.equal(await page.locator("#filename").textContent(), "<draft>.olst");
  assert.equal(await file.evaluate(node => node.files[0].name), "<draft>.olst");
  await file.setInputFiles([]);
  assert.equal(await page.locator("#filename").textContent(), "选择更新包");
  await page.locator("#language").click();
  assert.equal(await page.locator("#filename").textContent(), "Choose update");
  await interrupt();
  await page.locator("#status[data-state=stale]").waitFor();
  const stale = await page.locator("#feedback").textContent();
  await page.context().setOffline(true);
  await page.locator("#language").click();
  assert.notEqual(await page.locator("#feedback").textContent(), stale);
  assert.equal(await page.locator("#status").getAttribute("data-state"), "stale");
  await page.locator("#language").click();
  assert.equal(await page.locator("#feedback").textContent(), stale);
});

test("language changes retain the editor, paused chart and running trial", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const lang of ["en", "zh-CN"]) {
    const {page, network, push, tick} = await dashboard(t, browser, lang);
    await page.locator("#resources summary").click();
    await page.locator("#total[data-bytes]").waitFor();
    tick(101);
    await page.locator("#traffic-plot[data-points='1']").waitFor();
    tick(102);
    await page.locator("#traffic-plot[data-points='2']").waitFor();
    await page.locator("#wired-toggle").click();
    await page.locator("#traffic-plot").press("Home");
    const input = page.locator("#set-last");
    await input.fill("10.42.0.138");
    await input.evaluate(node => {
      node.setSelectionRange(2, 6);
      window.original = node;
      window.previous = window.emitEvent;
    });
    const snapshot = () => page.evaluate(() => [
      performance.timeOrigin, window.original === document.activeElement,
      window.original.value, window.original.selectionStart, window.original.selectionEnd,
      window.emitEvent === window.previous, document.querySelector("#traffic-plot").dataset.points,
      document.querySelector("#chart").dataset.points,
    ]);
    const before = await snapshot();
    assert.equal(before[1], true);
    const requests = [];
    page.on("request", r => requests.push(r.method() + " " + new URL(r.url()).pathname));
    const change = () => page.locator("#language").click();
    await change();
    assert.deepEqual(await snapshot(), before);
    assert.equal(await page.locator("#traffic-pause").getAttribute("data-state"), "held");
    assert.equal(await page.locator("html").getAttribute("lang"), lang === "en" ? "zh-CN" : "en");
    assert.deepEqual(requests.filter(r => r !== "GET /icons.svg"), []);
    network.deadline = 130;
    network.trial_id = "trial";
    await push();
    const remaining = page.locator("#wired-remaining");
    await remaining.filter({hasText:"28"}).waitFor();
    const old = await remaining.textContent();
    await change();
    const updated = await remaining.textContent();
    assert.notEqual(old, updated);
    assert.match(updated, /28/);
    tick(103);
    await remaining.filter({hasText:"27"}).waitFor();
    tick(130);
    await page.locator("#confirm:disabled").waitFor();
  }
});
