// Opt-in test. Only run against a new disposable FreeBSD lab guest.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { chromium } from "playwright-core";

const origin = "https://127.0.0.1:28443";
const password = (await readFile(process.env.FREEBSD_PASSWORD_FILE, "utf8")).trim();
assert(password);
const browser = await chromium.launch({executablePath:process.env.CHROME});
try {
  for (const locale of ["zh-CN", "en-US"]) {
    const context = await browser.newContext({
      locale, ignoreHTTPSErrors:true,
      httpCredentials:{origin, username:"admin", password},
    });
    const page = await context.newPage();
    page.setDefaultTimeout(120000);
    const field = page.locator("#set-lan");
    const address = page.locator("#lan-ip");
    const editable = page.locator("#apply:enabled");
    const confirm = page.locator("#confirm:enabled");
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));

    async function check(host) {
      const ip = "10.42.0." + host;
      await address.filter({hasText:ip + "/24"}).waitFor();
      assert.equal(await field.inputValue(), ip);
      console.log(locale, ip, await page.locator("#result").textContent());
    }
    async function submit(button, action) {
      const [response] = await Promise.all([
        page.waitForResponse(r => r.url() === origin + "/api/v1/" + action &&
          r.request().method() === "POST"),
        button.click(),
      ]);
      assert.equal(response.status(), 202);
      return response.request().postData();
    }
    async function trial(host) {
      await field.fill("10.42.0." + host);
      await submit(editable, "config");
      await confirm.waitFor();
      await check(host);
    }

    await page.goto(origin, {waitUntil:"domcontentloaded"});
    await address.filter({hasText:"10.42.0."}).waitFor();
    await page.locator("#wired-toggle").click();
    await editable.waitFor();
    await check(locale === "zh-CN" ? 1 : 2);
    let previous;
    if (locale === "zh-CN") {
      await trial(2);
      previous = await submit(confirm, "confirm");
      await editable.waitFor();
      await check(2);
    }
    await trial(3);
    if (previous) {
      const rejected = await page.evaluate(async body => {
        const response = await fetch("/api/v1/confirm", {
          method:"POST", headers:{"Content-Type":"application/json"}, body,
        });
        return response.status;
      }, previous);
      assert.equal(rejected, 409);
    }
    await editable.waitFor();
    await check(2);
    assert.deepEqual(errors, []);
    await context.close();
  }
} finally {
  await browser.close();
}
