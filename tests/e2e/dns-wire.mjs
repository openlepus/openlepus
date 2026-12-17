import assert from "node:assert/strict";
import { setTimeout as delay } from "node:timers/promises";

// Independent DNS packets shared by the Linux and firmware client tests.
export const A = 1, TXT = 16, AAAA = 28;
export const word = n => [n >> 8, n & 255];
export const long = n => [...word(n >>> 16), ...word(n & 65535)];
export const labels = name => [...name.split(".").flatMap(s => [s.length,...Buffer.from(s)]), 0];
export const opt = (size, version = 0, code = 0) => [0,0,41,...word(size),code,version,0,0,0,0];
export const rr = (type, data, ttl = 60) => [0xc0,12,...word(type),0,1,...long(ttl),...word(data.length),...data];
export const frame = packet => Buffer.from([...word(packet.length), ...packet]);

let serial = 0;
export function query(name, type = A, extra = []) {
  return Buffer.from([...word(++serial), 1,0, 0,1, 0,0, 0,0, 0,Number(extra.length > 0),
    ...labels(name), ...word(type), 0,1, ...extra]);
}

// The fixture sends only uncompressed questions. Resource records above
// use pointers to the question to exercise response compression.
export function answer(q, {record = [], authority = [], extra = [], code = 0, tc = false, aa = false, ra = true} = {}) {
  const end = q.indexOf(0, 12) + 5;
  return Buffer.from([q[0],q[1], 0x81 | (tc ? 2 : 0) | (aa ? 4 : 0), (ra ? 0x80 : 0) | code, 0,1, 0,Number(record.length > 0),
    0,Number(authority.length > 0), 0,Number(extra.length > 0), ...q.subarray(12,end),
    ...record, ...authority, ...extra]);
}

// Check the exact DNS response through an independent peer on the lab LAN.
export function leaseLookups(link, reader, source) {
  async function expect(name, result, {type = A, previous, timeout = 5000} = {}) {
    const start = performance.now();
    for (;;) {
      const request = query(name, type);
      const response = await link.dns(reader, source, request);
      // A delayed packet from another attempt must never satisfy a retry.
      assert.deepEqual(response.subarray(0,2), request.subarray(0,2));
      assert.deepEqual(response.subarray(12,request.length), request.subarray(12));
      const expected = answer(request, {
        aa:true, code:result === undefined ? 3 : 0, record:result ? rr(A, result, 0) : [],
      });
      const elapsed = performance.now() - start;
      if (response.equals(expected)) return elapsed;
      if (elapsed >= timeout || (result === undefined && !previous)) {
        assert.deepEqual(response, expected, name);
      }
      // Only the exact preceding local answer can race reconciliation.
      assert.deepEqual(response, answer(request, {
        aa:true, code:previous ? 0 : 3, record:previous ? rr(A, previous, 0) : [],
      }));
      await delay(60);
    }
  }
  async function removed(name, previous, timeout) {
    await expect(name, undefined, {previous, timeout});
    // A transient withdrawal of the entire snapshot during a file change
    // cannot prove the individual name was actually removed.
    await expect("reader.lan.test", source);
    await expect(name);
  }
  return {expect, removed};
}
