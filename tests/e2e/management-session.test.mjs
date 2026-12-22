import assert from "node:assert/strict";
import test from "node:test";
import { chromium } from "playwright-core";
import { dashboard } from "./interface-fixture.mjs";

for (const lang of ["en", "zh-CN"]) {
  test(`session reauthentication preserves the ${lang} dashboard draft`, async t => {
    const browser = await chromium.launch({channel:"chrome"});
    t.after(() => browser.close());
    const {page, network, push, closeHistory} = await dashboard(t, browser, lang, {
      origin:"https://10.42.0.1",
    });
    let commands = 0;
    page.on("request", request => {
      if (request.method() === "POST" && new URL(request.url()).pathname !== "/api/v1/events") commands++;
    });
    network.setup_lan = network.settings.lan;
    await push();
    await page.locator("#setup-edit").click();
    const draft = page.locator("#set-lan");
    await draft.fill("10.42.0.77");
    await draft.focus();
    await page.evaluate(() => {
      const original = window.fetch;
      window.managementLocked = true;
      window.fetch = (input, options) => input === "/api/v1/events" && window.managementLocked
        ? Promise.resolve(new Response(null, {status:401})) : original(input, options);
    });
    await closeHistory();
    const notice = page.locator("#session-notice");
    await notice.waitFor({state:"visible"});
    assert.equal(new URL(page.url()).pathname, "/");
    assert.equal(await draft.inputValue(), "10.42.0.77");
    assert(await draft.evaluate(node => document.activeElement === node));
    assert.match(await notice.innerText(), lang === "en" ? /another tab.*unsaved/ : /新标签页.*尚未提交/);
    const again = page.locator("#sign-in-again");
    assert.equal(await again.evaluate(node => node.form.target), "_blank");
    assert.equal(await again.evaluate(node => node.form.getAttribute("rel")), "noopener");
    assert.equal(await again.evaluate(node => new URL(node.form.action).pathname), "/login");
    const origin = new URL(page.url()).origin;
    await page.context().route(origin + "/login*", route => route.fulfill({contentType:"text/html",body:"<title>Sign in</title>"}));
    const [prompt] = await Promise.all([page.context().waitForEvent("page"), again.click()]);
    await prompt.waitForLoadState();
    assert.equal(prompt.url(), origin + "/login");
    await prompt.close();
    for (const theme of ["light", "dark"]) {
      await page.emulateMedia({colorScheme:theme});
      for (const width of [320,390,800,1280]) {
        await page.setViewportSize({width,height:844});
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `${lang}/${theme}/${width} overflow`);
        for (const button of [again, page.locator("#sign-out")]) {
          const box = await button.boundingBox();
          assert(box && box.width >= 44 && box.height >= 44, "authentication action is too small");
        }
      }
    }
    await page.evaluate(() => { window.managementLocked = false; });
    await notice.waitFor({state:"hidden"});
    await page.locator('#status[data-state="fresh"]').waitFor();
    assert.equal(await draft.inputValue(), "10.42.0.77");
    assert.equal(commands, 0, "authentication recovery replayed an operation");
  });
}
