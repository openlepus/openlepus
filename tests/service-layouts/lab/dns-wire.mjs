export const A = 1, TXT = 16, AAAA = 28;
export const word = n => [n >> 8, n & 255];
export const labels = name => [...name.split(".").flatMap(s => [s.length,...Buffer.from(s)]), 0];
let serial = 0;
export function query(name, type = A, extra = []) {
  return Buffer.from([...word(++serial), 1,0, 0,1, 0,0, 0,0, 0,Number(extra.length > 0),
    ...labels(name), ...word(type), 0,1, ...extra]);
}
