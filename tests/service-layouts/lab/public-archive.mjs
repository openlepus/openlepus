import assert from "node:assert/strict";
import { createHash } from "node:crypto";

export const sha = data => createHash("sha256").update(data).digest("hex");
export const artifact = data => ({bytes: data.length, sha256: sha(data)});

// A public newc archive ends before the separate device identity.
export function manifest(bytes) {
  const entries = [];
  for (let p = 0; p < bytes.length;) {
    assert.equal(bytes.toString("ascii", p, p + 6), "070701");
    const field = i => parseInt(bytes.toString("ascii", p + 6 + 8 * i, p + 14 + 8 * i), 16);
    const size = field(6), namesize = field(11);
    const path = bytes.toString("utf8", p + 110, p + 109 + namesize);
    if (path === "TRAILER!!!") {
      assert(bytes.subarray(p + 110 + namesize).every(b => b === 0), "unexpected overlay");
      return entries;
    }
    assert(!/(^|\/)admin\.(key|users|crt)$/.test(path));
    const start = (p + 110 + namesize + 3) & ~3;
    assert(start + size <= bytes.length);
    entries.push({
      path,
      mode: field(1).toString(8),
      uid: field(2),
      gid: field(3),
      ...artifact(bytes.subarray(start, start + size))
    });
    p = (start + size + 3) & ~3;
  }
  throw Error("incomplete root archive");
}
