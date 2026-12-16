import assert from "node:assert/strict";
import test from "node:test";
import { checkRescueBrowser, checkRescueScan } from "./rescue-browser.mjs";
import { checkRescueDnsRuntime, runFirmware } from "./rescue-guest.mjs";

test("Chrome reaches rescue.test over the ARM64 client's DHCP resolver", {timeout:120000}, async t => {
  for (const medium of [null, "damaged"]) {
    const name = medium ? "rescue-dhcp-dns-metrics" : "rescue-dhcp-dns";
    await runFirmware(t, name, medium, async (dir, samples) => {
      await checkRescueBrowser(t, dir, {mode:"dns", media:medium ?? "missing"});
      if (medium) await checkRescueDnsRuntime(t, samples);
      else assert.equal(samples.length, 0);
    });
  }
});

test("the recovery name resolves again before a read-only scan completes", {timeout:60000}, async t => {
  await runFirmware(t, "rescue-dhcp-dns-metrics", "blank", async (dir, samples) => {
    await checkRescueScan(t, dir, {mode:"dns"});
    await checkRescueDnsRuntime(t, samples);
  });
});
