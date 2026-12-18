import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot } from "./router-lab.mjs";

// Each sample starts with a new disk and a single authenticated request.
// Keep the first failure. Never retry a connection to an existing guest.
const boots = Number(process.env.OPENLEPUS_HTTPS_BOOTS || 1);
assert(Number.isInteger(boots) && boots >= 1 && boots <= 50);
let failed = false;
for (let i = 1; i <= boots; i++) test("first wired HTTPS GET, cold boot " + i, {timeout:30000}, async t => {
  if (failed) return t.skip("stopped at the first failure");
  failed = true;
  const dir = await mkdtemp("/tmp/openlepus-first-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const port = await loopbackPort();
  const wired = {wan:"eth1", lan:"eth0"};
  const router = boot(t, dir, "router", [["wan","11:01"],["lan","12:01"]], port, {wired});
  await router.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  http:\/\/127\.0\.0\.1:8787\/$/]);
  await admin(t, port, {identity:"wired", router, firstOnly:true});
  failed = false;
});
