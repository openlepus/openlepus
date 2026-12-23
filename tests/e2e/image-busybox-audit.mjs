// Guest callers use Buffer views into the original archive. The MoonBit parser
// supplies checked offsets, including newc padding and hard-link metadata.
import core from "./host/_build/js/debug/build/shared/shared.js";

export function checked(json) {
  const result = JSON.parse(json);
  if (typeof result === "string") throw Error(result);
  return result;
}

export function readNewc(archive) {
  const rows = checked(core.archive_index(core.open_archive(archive)));
  return new Map(rows.map(({offset, length, ...entry}) =>
    [entry.name, {...entry, data:archive.subarray(offset, offset + length)}]));
}

export function inventory(entries) {
  const result = core.new_inventory();
  for (const [name, file] of entries) {
    core.put_entry(result, name, file.mode, file.nlink, file.inode, file.data);
  }
  return result;
}

export function auditBusybox(archive) {
  return checked(core.audit_json(core.open_archive(archive)));
}
