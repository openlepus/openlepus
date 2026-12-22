import assert from "node:assert/strict";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { negotiate } from "./http2.mjs";
import test from "node:test";
import { connect } from "node:tls";
import { once } from "node:events";
import { chromium } from "playwright-core";
import { buildPath } from "./artifacts.mjs";
import { submitSignIn } from "./management-login.mjs";
import { observeDashboard } from "./observations.mjs";
import { setupCard } from "./setup-card.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot } from "./router-lab.mjs";
import { readOnlyWired } from "./wired-settings.mjs";

// Each sample starts with a new disk and probes the first TLS request.
// The follow-up signs in and requires a complete authenticated dashboard response.
// Keep the first failure. Never retry a connection to an existing guest.
const boots = Number(process.env.OPENLEPUS_HTTPS_BOOTS || 1);
assert(Number.isInteger(boots) && boots >= 1 && boots <= 50);
let failed = false;
for (let i = 1; i <= boots; i++) {
  const readOnly = i % 2 === 0;
  const profile = readOnly ? "split" : "dhcp";
  test("first wired HTTPS GET, cold boot " + i + " (" + profile + ")", {timeout:30000}, async t => {
    if (failed) return t.skip("stopped at the first failure");
    failed = true;
    const dir = await mkdtemp("/tmp/openlepus-first-");
    t.after(() => rm(dir, {recursive:true, force:true}));
    const wired = readOnly ? await readOnlyWired(dir) : {wan:"eth1", lan:"eth0"};
    const port = await loopbackPort();
    const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port, {
      wired, profile, startup:readOnly,
    });
    await router.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  manager ready$/]);
    await admin(t, port, {identity:"wired", router, firstOnly:true});
    failed = false;
  });
}

test("negotiate wired HTTPS and isolate HTTP/2 requests", {timeout:60000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-http2-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const port = await loopbackPort();
  const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port, {
    wired:{wan:"eth1", lan:"eth0"}, profile:"native",
  });
  await router.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  manager ready$/]);
  await negotiate(port);
});


test("a fresh Chrome profile signs in offline, signs out and requires login after a cold boot", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-login-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const port = await loopbackPort();
  const origin = "https://127.0.0.1:" + port;
  const wired = {wan:"eth1", lan:"eth0"};
  const start = async reuseState => {
    const guest = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port, {
      wired, profile:"native", reuseState,
    });
    await guest.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  manager ready$/]);
    return guest;
  };
  const card = setupCard("wired");
  const ca = await readFile(buildPath("wired", "server.crt"));
  async function verifyPeer() {
    const peer = connect({host:"127.0.0.1", port, ca, ALPNProtocols:["http/1.1"]});
    peer.setTimeout(8000, () => peer.destroy(new Error("certificate check timeout")));
    try {
      await once(peer, "secureConnect");
      const certificate = peer.getPeerCertificate();
      assert(certificate.subject.CN === card.device, "certificate name differs from the setup card");
      assert(certificate.fingerprint256 === card.fingerprint, "certificate fingerprint differs from the setup card");
    } finally {
      peer.destroy();
    }
  }
  const guest = await start(false);
  await verifyPeer();
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  for (const locale of ["en-US", "zh-CN"]) {
    const context = await browser.newContext({locale, viewport:{width:390,height:844}});
    const page = await context.newPage();
    await observeDashboard(page);
    await assert.rejects(page.goto(origin), /ERR_CERT_AUTHORITY_INVALID/);
    await page.locator("#details-button").click();
    // The live peer was independently matched to the private test card.
    await page.locator("#proceed-link").click();
    await page.waitForURL(url => url.pathname === "/login");
    assert.equal(await page.locator("html").getAttribute("lang"), locale === "en-US" ? "en" : "zh-CN");
    const api = () => page.evaluate(async () => {
      const response = await fetch("/api/v1/system");
      return [response.status, response.headers.get("WWW-Authenticate")];
    });
    async function signedOut() {
      const target = origin + "/api/v1/system";
      const probe = await page.context().newPage();
      try {
      const [response] = await Promise.all([
        probe.waitForResponse(r => r.url() === target),
        probe.goto(target).catch(error => {
          // Chrome can reject a main-frame navigation for an empty 401.
          assert.match(error.message, /ERR_HTTP_RESPONSE_CODE_FAILURE/);
        }),
      ]);
      assert.equal(response.status(), 401);
      assert.equal(response.headers()["www-authenticate"], undefined);
      } finally { await probe.close(); }
      assert.equal(new URL(page.url()).pathname, "/login");
    }
    await signedOut();

    await submitSignIn(page, card.username, "incorrect-test-password", {accepted:false});
    await submitSignIn(page, card.username, card.password);
    await page.locator('#status[data-state="fresh"]').waitFor();
    assert.deepEqual(await api(), [200, null]);
    const original = (await page.context().cookies(origin)).find(c => c.name === "__Host-openlepus-session");
    assert(original?.secure && original.httpOnly && original.sameSite === "Strict", "expected a protected cookie");
    await page.reload();
    await page.locator('#status[data-state="fresh"]').waitFor();
    await page.locator("#sign-out").click();
    await page.waitForURL(url => url.pathname === "/login");
    await signedOut();
    assert(!(await page.context().cookies(origin)).some(c => c.name === original.name), "logout left the session cookie behind");

    if (locale === "zh-CN") {
      await submitSignIn(page, card.username, card.password);
      await page.locator('#status[data-state="fresh"]').waitFor();
      await guest.stop();
      await start(true);
      await verifyPeer();
      await page.goto(origin);
      await page.waitForURL(url => url.pathname === "/login");
      await signedOut();
      await submitSignIn(page, card.username, card.password);
      await page.locator('#status[data-state="fresh"]').waitFor();
      assert.deepEqual(await api(), [200, null]);
    }
    await context.close();
  }
});
