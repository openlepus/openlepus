import {readFile, stat} from "node:fs/promises";
import path from "node:path";
import {pathToFileURL} from "node:url";

// gen_init_cpio emits newc archives. Reject malformed, oversized or ambiguous
// input instead of silently treating an incomplete archive as BusyBox-free.
export function readNewc(archive) {
  if (archive.length > 256 * 1024 * 1024) throw Error("archive exceeds audit limit");
  const entries = new Map();
  let pos = 0, ended = false;
  const aligned = n => (n + 3) & ~3;
  const number = (start, length) => {
    const value = archive.toString("ascii", start, start + length);
    if (!/^[0-9a-fA-F]+$/.test(value)) throw Error("invalid newc number");
    return Number.parseInt(value, 16);
  };
  while (pos < archive.length) {
    if (pos + 110 > archive.length || archive.toString("ascii", pos, pos + 6) !== "070701") {
      throw Error("invalid newc header");
    }
    const fields = Array.from({length:13}, (_, i) => number(pos + 6 + 8 * i, 8));
    const [ino, mode, uid, gid, nlink, , size, devMajor, devMinor, rdevMajor, rdevMinor, namesize] = fields;
    if (namesize < 1 || namesize > 4096 || pos + 110 + namesize > archive.length) throw Error("invalid newc name");
    const nameBytes = archive.subarray(pos + 110, pos + 110 + namesize);
    if (nameBytes.at(-1) !== 0 || nameBytes.subarray(0, -1).includes(0)) throw Error("invalid newc name terminator");
    const rawName = new TextDecoder("utf-8", {fatal:true}).decode(nameBytes.subarray(0, -1));
    const dataStart = aligned(pos + 110 + namesize), end = dataStart + size;
    if (end > archive.length || aligned(end) > archive.length) throw Error("truncated newc data");
    pos = aligned(end);
    if (rawName === "TRAILER!!!") {
      if (size !== 0) throw Error("invalid newc trailer");
      ended = true;
      break;
    }
    const parts = rawName.split("/").filter(p => p !== "" && p !== ".");
    if (rawName.startsWith("/") || parts.includes("..") || parts.length === 0 && rawName !== ".") {
      throw Error("unsafe newc path");
    }
    const name = "/" + parts.join("/");
    if (entries.has(name)) throw Error("duplicate newc path");
    if (entries.size >= 65536) throw Error("too many archive entries");
    entries.set(name, {name, mode, uid, gid, nlink, rdevMajor, rdevMinor,
      inode:`${devMajor}:${devMinor}:${ino}`, data:archive.subarray(dataStart, end)});
  }
  if (!ended) throw Error("missing newc trailer");
  if (archive.subarray(pos).some(byte => byte !== 0)) throw Error("unexpected trailing archive data");
  return entries;
}

function isBusyboxName(name) {
  return /^busybox(?:[-.].*)?$/i.test(path.posix.basename(name));
}

function linkTarget(data) {
  // Linux gen_init_cpio includes a trailing NUL in symlink payloads; GNU
  // cpio omits it. Both formats are accepted, but embedded NULs are not.
  const bytes = data.at(-1) === 0 ? data.subarray(0, -1) : data;
  if (bytes.length === 0 || bytes.includes(0)) throw Error("invalid symlink target");
  return new TextDecoder("utf-8", {fatal:true}).decode(bytes);
}

// This inventory detects known paths, symlink/hardlink aliases, BusyBox ELF
// version strings and executable scripts that invoke BusyBox or require a
// conventional shell. It is evidence for image review, not proof that no
// runtime code can attempt an absent external command.
export function auditBusybox(archive) {
  const entries = readNewc(archive), findings = new Map(), busyInodes = new Set();
  const add = (name, reason) => findings.set(`${name}\0${reason}`, {name, reason});
  for (const item of entries.values()) {
    const kind = item.mode & 0o170000;
    if (isBusyboxName(item.name)) {
      add(item.name, "busybox-named entry");
      if (kind === 0o100000) busyInodes.add(item.inode);
    }
    if (kind === 0o100000 && item.data.subarray(0, 4).equals(Buffer.from([0x7f, 0x45, 0x4c, 0x46])) &&
        item.data.includes(Buffer.from("BusyBox v"))) {
      add(item.name, "busybox ELF signature");
      busyInodes.add(item.inode);
    }
  }
  function resolvesToBusybox(name, visited = new Set()) {
    if (isBusyboxName(name)) return true;
    if (visited.has(name) || visited.size >= 64) throw Error("invalid symlink chain");
    visited.add(name);
    const item = entries.get(name);
    if (!item) return false;
    const kind = item.mode & 0o170000;
    if (kind === 0o100000) return busyInodes.has(item.inode);
    if (kind !== 0o120000) return false;
    const target = linkTarget(item.data);
    const resolved = path.posix.resolve(path.posix.dirname(name), target);
    return resolvesToBusybox(resolved, visited);
  }
  function existsInImage(name, visited = new Set()) {
    if (visited.has(name) || visited.size >= 64) throw Error("invalid symlink chain");
    visited.add(name);
    const item = entries.get(name);
    if (!item) return false;
    if ((item.mode & 0o170000) !== 0o120000) return (item.mode & 0o170000) === 0o100000 && (item.mode & 0o111) !== 0;
    const target = linkTarget(item.data);
    return existsInImage(path.posix.resolve(path.posix.dirname(name), target), visited);
  }
  for (const item of entries.values()) {
    const kind = item.mode & 0o170000;
    if (kind === 0o120000 && resolvesToBusybox(item.name)) add(item.name, "link to busybox");
    if (kind === 0o100000 && item.nlink > 1 && busyInodes.has(item.inode) && !isBusyboxName(item.name)) {
      add(item.name, "hard link to busybox");
    }
    if (kind === 0o100000 && (item.mode & 0o111) && item.data.subarray(0, 2).equals(Buffer.from("#!"))) {
      if (item.data.length > 1024 * 1024) throw Error("script exceeds audit limit");
      const script = item.data.toString("utf8");
      const args = script.split("\n", 1)[0].slice(2).trim().split(/\s+/);
      const interpreter = args[0];
      if (!interpreter.startsWith("/") || !existsInImage(interpreter)) add(item.name, "script interpreter absent");
      if (/\bbusybox\b/i.test(script) || interpreter.startsWith("/") && resolvesToBusybox(interpreter)) {
        add(item.name, "script depends on busybox");
      }
      const programs = path.posix.basename(interpreter) === "env" ? args.slice(1) : [interpreter];
      if (programs.some(program => ["sh", "ash", "bash"].includes(path.posix.basename(program)))) {
        add(item.name, "script requires a shell");
      }
    }
  }
  return [...findings.values()].sort((a, b) =>
    a.name < b.name ? -1 : a.name > b.name ? 1 : a.reason < b.reason ? -1 : a.reason > b.reason ? 1 : 0);
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  if (process.argv.length !== 3) {
    console.error("usage: moon run tools/e2e.mbtx -- audit-image IMAGE.cpio");
    process.exitCode = 2;
  } else {
    try {
      if ((await stat(process.argv[2])).size > 256 * 1024 * 1024) throw Error("archive exceeds audit limit");
      const findings = auditBusybox(await readFile(process.argv[2]));
      console.log(JSON.stringify(findings, null, 2));
      if (findings.length) process.exitCode = 1;
    } catch (error) {
      console.error(`image audit failed: ${error.message}`);
      process.exitCode = 2;
    }
  }
}
