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
