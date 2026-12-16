import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { boot, servicesProfile } from "./router-lab.mjs";

test(servicesProfile + " serves DNS over TCP from both leased client interfaces", {timeout:75000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-transport-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const probe = {dnsProbe:true};
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, probe);
  await router.expect(/routing ready/);
  const peer = boot(t, dir, "lease", [["lan","02:02"]], undefined, probe);
  const check = async (guest, role) => {
    const [, state] = await guest.expect(new RegExp("^dns tcp " + role + " (ready|failed)$"), 60000);
    assert.equal(state, "ready", role);
  };
  await Promise.all([check(peer, "wired"), check(router, "wireless")]);
});
