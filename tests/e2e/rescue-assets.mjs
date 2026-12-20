import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

// Rescue matches the parsed path without its query. Only the writable
// firmware includes the transfer client, even before a disk is selected.
export async function checkRescueAssets(origin, writable) {
  for (const [path, mime, cache] of [
    ["/mark.webp", "image/webp", null],
    ["/transfer.js", "text/javascript", "no-store"],
  ]) {
    const available = writable || path === "/mark.webp";
    const expected = await readFile("apps/dashboard/public" + path);
    assert(expected.length > 0 && expected.length <= 16000, path);
    for (const suffix of ["", "?v=1", "/missing"]) {
      const reply = await fetch(origin + path + suffix, {signal:AbortSignal.timeout(10000)});
      const body = Buffer.from(await reply.arrayBuffer());
      if (available && suffix !== "/missing") {
        assert.equal(reply.status, 200, path + suffix);
        assert.equal(reply.headers.get("content-type"), mime, path);
        assert.equal(reply.headers.get("cache-control"), cache, path);
        assert(body.equals(expected), path);
      } else {
        assert.equal(reply.status, 404, path + suffix);
        assert.equal(body.length, 0);
      }
    }
    const denied = await fetch(origin + path, {method:"POST", body:"", signal:AbortSignal.timeout(10000)});
    assert.equal(denied.status, 405, path);
    assert.equal(denied.headers.get("allow"), "GET");
    assert.equal((await denied.arrayBuffer()).byteLength, 0);
  }
}
