import assert from "node:assert/strict";
import test from "node:test";
import {PassThrough} from "node:stream";
import { checkRescueBrowser, checkRescueScan } from "./rescue-browser.mjs";
import { checkRescueDnsRuntime, runFirmware } from "./rescue-guest.mjs";
import {withRescuePeer} from "./rescue-peer.mjs";

test("Rescue DNS and HTTP remain usable after the client's automatic lease renewal", {timeout:75000}, async t => {
  await runFirmware(t, "rescue-dhcp-dns-metrics", null, async (dir, samples) => {
    await withRescuePeer(t, dir, "dns-auto", async peer => {
      async function read(path, event = false) {
        const sink = new PassThrough();
        let text = "";
        const complete = new Promise((resolve, reject) => {
          sink.on("data", bytes => {
            text += bytes.toString("utf8");
            assert(text.length <= 32768, "bounded recovery response");
            if (event && text.includes("data: missing idle")) {
              resolve(text);
              sink.destroy();
            }
          });
          sink.once("end", () => resolve(text));
          sink.once("error", reject);
        });
        assert(peer.open(path, sink));
        return Promise.race([complete, peer.failed]);
      }
      const first = await read("/en");
      assert.match(first, /^HTTP\/1\.[01] 200 /);
      assert.match(first, /No system disk detected/);
      const renewed = await peer.automatic();
      const after = await read("/en");
      assert.match(after, /^HTTP\/1\.[01] 200 /);
      assert.match(after, /No system disk detected/);
      const event = await read("/events", true);
      assert.match(event, /^HTTP\/1\.[01] 200 /);
      assert.match(event, /data: missing idle/);
      t.diagnostic("automatic renewal " + JSON.stringify(renewed) + ", fresh DNS/HTTP/event after renewal");
    });
    await checkRescueDnsRuntime(t, samples);
  });
});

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
