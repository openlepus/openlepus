import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { profiles } from "./profiles.mjs";

// Apply the review threshold to each metric after excluding unresolved observations.
function cell(samples, eligible) {
  const v = samples.filter(Number.isFinite).sort((a, b) => a - b);
  if (!v.length) return "—";
  const count = " (" + v.length + "/" + samples.length + ")";
  const format = n => Number(n.toFixed(2));
  if (!eligible || v.length < 20) {
    const middle = Math.floor(v.length / 2);
    const median = v.length % 2 ? v[middle] : (v[middle - 1] + v[middle]) / 2;
    return "median " + format(median) + " / max " + format(v.at(-1)) + count;
  }
  const rank = p => format(v[Math.ceil(p * v.length) - 1]);
  return "p50 " + rank(.5) + " / p95 " + rank(.95) + count;
}

function idle({mode, windowSec, packages}, {profile, frames, loops}) {
  const [a, b] = frames;
  const owner = frame => frame.processes.find(p => p.exe === "/network");
  const first = owner(a), last = owner(b);
  const span = (b.sys.at_us - a.sys.at_us) / 1e6;
  assert(span >= windowSec && span < windowSec + .5, "unexpected idle window");
  assert(first.pid === last.pid && first.born === last.born);
  let wakes;
  if (mode === "counted") {
    const [start, stop, count, reported] = loops[0];
    assert(stop - start === 1000 * windowSec && reported >= stop && reported - stop < 2000 && count > 0);
    wakes = count * 60 / windowSec;
  }
  const providers = frame => frame.processes.filter(p => p.role);
  const workers = providers(b);
  const delta = (process, key) => {
    const before = a.processes.find(p => p.pid === process.pid && p.born === process.born);
    assert(before && before.exe === process.exe && before.role === process.role &&
      before.flags === process.flags, "process replaced during idle");
    assert(process[key] >= before[key], "counter decreased during idle");
    return process[key] - before[key];
  };
  const observer = b.processes.find(p => p.exe === "/x3");
  const manager = b.processes.find(p => p.exe === "/router" && p.flags === 0);
  const https = b.processes.find(p => p.pid === b.pidfiles.https);
  const instances = new Set(frames.flatMap(providers).map(p => p.pid + "/" + p.born));
  const pss = frame => providers(frame).reduce((n, p) => n + p.pss_kib, 0);
  const configs =
      ["/run/rules", "/run/wan.servers"].map(k => b.files[k]).filter(n => n >= 0);
  const ms = ticks => ticks * 1000 / b.sys.hz;
  const image = packages[profile];
  const byRole = {};
  for (const role of ["combined", "dhcp", "dns"]) {
    const p = workers.find(worker => worker.role === role);
    const label = role === "combined" ? "Combined" : role.toUpperCase();
    byRole[label + " executable (bytes)"] = image.binaries.find(b => b.role === role)?.elf.bytes;
    byRole[label + " PSS (KiB)"] = p?.pss_kib;
    byRole["Max sampled " + label + " PSS (KiB)"] = p ?
        Math.max(...frames.map(f => providers(f).find(worker => worker.role === role).pss_kib)) : undefined;
    byRole[label + " main-thread voluntary switches/min"] = p ? delta(p, "main_vcs") * 60 / span : undefined;
    byRole[label + " CPU (ms)"] = p ? ms(delta(p, "ticks")) : undefined;
    byRole[label + " CPU (ms/min)"] = p ? ms(delta(p, "ticks")) * 60 / span : undefined;
  }
  return {
    "Public root (bytes)": image.root.bytes,
    "Public root gzip -1 (bytes)": image.gzip.bytes,
    "Distinct provider executables (bytes)": image.providerBytes,
    "Idle interval (s)": span,
    "Wired wait returns/min": wakes,
    "Owner main-thread voluntary switches/min": (last.main_vcs - first.main_vcs) * 60 / span,
    "Provider main-thread voluntary switches/min": workers.reduce((n, p) => n + delta(p, "main_vcs"), 0) * 60 / span,
    "Owner CPU (ms)": ms(last.ticks - first.ticks),
    "Owner CPU (ms/min)": ms(last.ticks - first.ticks) * 60 / span,
    "Owner PSS (KiB)": last.pss_kib,
    "Manager CPU (ms/min)": ms(delta(manager, "ticks")) * 60 / span,
    "Manager PSS (KiB)": manager.pss_kib,
    "HTTPS CPU (ms/min)": ms(delta(https, "ticks")) * 60 / span,
    "HTTPS PSS (KiB)": https.pss_kib,
    "Provider CPU (ms)": ms(workers.reduce((n, p) => n + delta(p, "ticks"), 0)),
    "Observer CPU (ms)": ms(delta(observer, "ticks")),
    "Guest busy (ms)": ms(b.sys.busy - a.sys.busy),
    "Guest idle (ms)": ms(b.sys.idle - a.sys.idle),
    "Idle tasks created": b.sys.created - a.sys.created,
    "Service processes": b.serviceCount,
    "Provider instances observed per boot": instances.size,
    "Guest total (KiB)": b.mem.total_kib,
    "Guest used (KiB)": b.mem.used_kib,
    "Max sampled guest used (KiB)": Math.max(...frames.map(f => f.mem.used_kib)),
    "Service PSS (KiB)": b.servicePssKiB,
    "Max sampled service PSS (KiB)": Math.max(...frames.map(f => f.servicePssKiB)),
    "Observer PSS (KiB)": observer.pss_kib,
    "Provider PSS (KiB)": pss(b),
    "Max sampled provider PSS (KiB)": Math.max(...frames.map(pss)),
    ...byRole,
    "Provider argv bytes": workers.reduce((n, p) => n + p.argv_bytes, 0),
    "Known generated config files": configs.length,
    "Known generated config bytes": configs.reduce((a, b) => a + b, 0),
  };
}

export function summary(meta, runs) {
  const included = Object.entries(profiles).filter(([, profile]) => runs.some(r => r.profile === profile));
  const groups = included.map(([, profile]) => runs.filter(r => r.profile === profile));
  assert.equal(groups.flat().length, runs.length, "unknown profile");
  const columns = included.map(([letter, profile]) => letter + " " + profile);
  const eligible = groups.map(g => meta.cpus === 1 && g.length >= 3);
  const lines = [
    "| Metric (valid/total) | " + columns.join(" | ") + " |",
    "| --- |" + " ---: |".repeat(groups.length)
  ];
  if (meta.cpus === 2) lines.unshift("Exploratory two-vCPU control", "");
  const row = (name, values) => {
    const cells = values.map((samples, i) => cell(samples, eligible[i]));
    lines.push("| " + name + " | " + cells.join(" | ") + " |");
  };
  const steady = groups.map(g => g.map(r => idle(meta, r)));
  for (const key of Object.keys(steady.flat()[0])) row(key, steady.map(g => g.map(v => v[key])));
  if (meta.confirmations === 0) {
    if (meta.workload === "managed") row("Network frames", groups.map(g => g.map(r => r.updates)));
    return lines.join("\n");
  }
  for (const kind of ["trial", "confirm"]) {
    // Exclude the final unconfirmed trial from the normal change sample.
    const series = groups.map(g => g.flatMap(r => r.samples.slice(0, -2).filter(e => e.kind === kind)));
    const time = (name, delta) =>
        row(kind + " " + name + " (ms)", series.map(g => g.map(s => delta(s) / 1000)));
    time("delivery to open", s => s.coalesced ? NaN : s.open_us - s.submit_us);
    time("open to publication", s => s.coalesced ? NaN : s.active_us - s.open_us);
    time("publication to readback", s => s.read_us - s.active_us);
    time("publication to TXT", s => s.dns_us - s.active_us);
    time("delivery to TXT", s => s.dns_us - s.submit_us);
    row(kind + " HTTPS duration (ms)", series.map(g => g.map(s => s.https_ms)));
  }
  for (const field of ["active", "dns"]) {
    row("Deadline to " + field + " (ms)", groups.map(g => g.map(r => {
      const s = r.samples.at(-1);
      return (s[field + "_us"] - s.deadline_us) / 1000;
    })));
  }
  return lines.join("\n");
}

// Re-render a complete controller run without starting a guest or changing the captures.
if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  assert.equal(process.argv.length, 3, "Supply one controller result directory");
  const read = name => JSON.parse(readFileSync(join(process.argv[2], name), "utf8"));
  const meta = read("metadata.json");
  assert(/^[ABCDE]{1,20}$/.test(meta.order) && [1, 2].includes(meta.cpus));
  const runs = [...meta.order].map((letter, i) => {
    const file = "boot-" + (i + 1) + ".json";
    const run = read(file);
    assert.equal(run.profile, profiles[letter], file);
    assert.equal(run.samples.length, meta.confirmations ? 2 * meta.confirmations + 2 : 0, file);
    assert.equal(run.frames.length, run.samples.length + 2, file);
    if (meta.confirmations) assert.equal(run.samples.at(-1).kind, "rollback", file);
    return run;
  });
  console.log(summary(meta, runs));
}
