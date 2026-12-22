import { chromium } from "playwright-core";
import fs from "node:fs";
import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";
const browser = await chromium.launch({
  executablePath: process.env.CHROME,
  args: ["--disable-background-networking", "--no-proxy-server"],
});
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const ip = (n) => "10." + n + ".0.1",
  origin = (n) => "https://" + ip(n);
let page, ctx;
const id = (x) => page.locator("#" + x);
function log(...a) {
  console.log(new Date().toISOString(), ...a);
}
function renew(n, tag) {
  log("reacquire", tag);
  execFileSync("bash", ["client", String(n), tag], { stdio: "inherit" });
}
async function shot(tag) {
  log(
    tag,
    page.url(),
    await id("lan-ip").textContent(),
    await id("set-lan").inputValue(),
    await id("result").textContent(),
  );
  await id("wired-editor").screenshot({ path: tag + ".png", timeout: 3000 });
  await page.screenshot({ path: tag + "-all.png", fullPage: true });
}
async function visit(n, pending = false, locale = "zh-CN") {
  if (ctx) await ctx.close();
  ctx = await browser.newContext({
    ignoreHTTPSErrors: true,
    locale,
  });
  page = await ctx.newPage();
  page.setDefaultTimeout(24000);
  page.on("pageerror", (e) => log("pageerror", e.message));
  page.on("response", (r) => {
    if (r.url().includes("/api/") || r.status() >= 400)
      log(r.status(), r.url());
  });
  const response = await page.goto(origin(n), { waitUntil: "domcontentloaded" });
  assert.equal(response.status(), 200);
  assert.equal(await response.headerValue("www-authenticate"), null);
  assert.equal(await page.evaluate(() => performance.getEntriesByType("navigation")[0].nextHopProtocol), "h2");
  await id("lan-ip")
    .filter({ hasText: ip(n) + "/24" })
    .waitFor();
  if ((await id("wired-toggle").getAttribute("aria-expanded")) !== "true")
    await id("wired-toggle").click();
  await id((pending ? "confirm" : "apply") + ":enabled").waitFor();
  assert.equal(await id("set-lan").inputValue(), ip(n));
  assert.equal(await id("set-first").inputValue(), ip(n) + "00");
  assert.equal(await id("set-last").inputValue(), ip(n) + "50");
  await shot("visit" + n + (pending ? "trial" : "stable") + locale);
}
async function submit(n) {
  for (const [name, suffix] of [
    ["lan", ""],
    ["first", "00"],
    ["last", "50"],
  ])
    await id("set-" + name).fill(ip(n) + suffix);
  const [r] = await Promise.all([
    page.waitForResponse((r) => r.url().endsWith("/api/v1/config")),
    id("apply:enabled").click(),
  ]);
  log("apply", n, r.status(), await r.text());
  assert.equal(r.status(), 202);
  await ctx.close();
  ctx = null;
  await sleep(1800);
  renew(n, "trial" + n);
}
async function consoleCmd(command) {
  log("guest", command);
  execFileSync("socat", ["-t", "1", "-", "UNIX-CONNECT:console.sock"], {
    input: command + "\r",
  });
  await sleep(900);
}
async function stop(n) {
  await consoleCmd("/bin/sh /haltmgr");
  await consoleCmd("/bin/sh /status");
  const status = execFileSync(
    "curl",
    [
      "--noproxy",
      "*",
      "-sS",
      "--cacert",
      "root/etc/admin.crt",
      "-o",
      "/dev/null",
      "-w",
      "%{http_code}",
      "--max-time",
      "5",
      origin(n) + "/api/v1/system",
    ],
    { encoding: "utf8" },
  );
  log("Manager down, API", status);
  assert.equal(status, "502");
}
async function restart() {
  await consoleCmd("/bin/sh /manager");
  await consoleCmd("/bin/sh /status");
}
try {
  renew(42, "baseline");
  await visit(42);
  await submit(43);
  await stop(43);
  renew(43, "mgrdown43");
  await restart();
  await visit(43, true);
  const [response] = await Promise.all([
    page.waitForResponse((r) => r.url() === origin(43) + "/api/v1/confirm"),
    id("confirm:enabled").click(),
  ]);
  assert.equal(response.status(), 202);
  await id("apply:enabled").waitFor();
  await shot("confirmed43");
  await submit(44);
  await stop(44);
  renew(44, "mgrdown44");
  await sleep(31000);
  await consoleCmd("/bin/sh /status");
  renew(43, "rollbackWithoutManager");
  const serial = fs.readFileSync("boot.log", "utf8");
  assert.match(
    serial.slice(serial.lastIndexOf("# /bin/sh /status")),
    /DEAD m [0-9]+/,
  );
  await restart();
  await visit(43, false, "en-US");
  const current = page.url();
  let docs = 0;
  page.on("request", (r) => {
    if (r.resourceType() === "document") docs++;
  });
  await stop(43);
  await sleep(3000);
  const resumed = page.waitForResponse(
    (r) => r.url().endsWith("/api/v1/events") && r.status() === 200,
    { timeout: 35000 },
  );
  await restart();
  await resumed;
  await id("apply:enabled").waitFor();
  assert.equal(page.url(), current);
  assert.equal(docs, 0);
  await shot("reconnected");
  log("PASS existing document", docs);
} catch (e) {
  log("FAIL", e.message);
  if (page && !page.isClosed()) {
    console.log((await page.locator("body").innerText()).slice(0, 680));
    await page.screenshot({ path: "failure.png", fullPage: true });
  }
  process.exitCode = 1;
} finally {
  await browser.close();
}
