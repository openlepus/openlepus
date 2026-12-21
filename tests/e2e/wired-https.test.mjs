import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { negotiate } from "./http2.mjs";
import test from "node:test";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot } from "./router-lab.mjs";
import { readOnlyWired } from "./wired-settings.mjs";

// Each sample starts with a new disk and a single authenticated request.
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
