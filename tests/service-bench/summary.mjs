import assert from "node:assert/strict";

// Nearest ranks, preserving missing observations and the sample count.
function cell(samples) {
  const v = samples.filter(Number.isFinite).sort((a, b) => a - b);
  if (!v.length) return "—";
  const rank = p => Number(v[Math.ceil(p * v.length) - 1].toFixed(2));
  return rank(.5) + " / " + rank(.95) + " (" + v.length + "/" + samples.length + ")";
}

function idle({mode, windowSec}, {frames, loops}) {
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
  const dns = b.processes.filter(p => p.exe === "/usr/sbin/dnsmasq");
  const delta = (process, key) => {
    const before = a.processes.find(p => p.pid === process.pid && p.born === process.born);
    assert(before, "process replaced during idle");
    return process[key] - before[key];
  };
  const observer = b.processes.find(p => p.exe === "/x3");
  const instances = new Set(frames.flatMap(f => f.processes)
                                .filter(p => p.exe === "/usr/sbin/dnsmasq")
                                .map(p => p.pid + "/" + p.born));
  const configs =
      ["/rules", "/run/admin-listen.conf", "/run/wan.servers"].map(k => b.files[k]).filter(n => n >= 0);
  const ms = ticks => ticks * 1000 / b.sys.hz;
  return {
    "Idle interval (s)": span,
    "Wired wait returns/min": wakes,
    "Owner main-thread voluntary switches/min": (last.main_vcs - first.main_vcs) * 60 / span,
    "Provider voluntary switches/min": dns.reduce((n, p) => n + delta(p, "main_vcs"), 0) * 60 / span,
    "Owner CPU (ms)": ms(last.ticks - first.ticks),
    "Provider CPU (ms)": ms(dns.reduce((n, p) => n + delta(p, "ticks"), 0)),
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
    "Provider PSS (KiB)": dns.reduce((n, p) => n + p.pss_kib, 0),
    "Provider argv bytes": dns.reduce((n, p) => n + p.argv_bytes, 0),
    "Known generated config files": configs.length,
    "Known generated config bytes": configs.reduce((a, b) => a + b, 0),
  };
}

export function summary(meta, runs) {
  const groups = ["combined", "split"].map(profile => runs.filter(r => r.profile === profile));
  const lines = ["| p50 / p95 (valid/total) | Combined | Split |", "| --- | ---: | ---: |"];
  const row = (name, values) => lines.push("| " + name + " | " + values.map(cell).join(" | ") + " |");
  const steady = groups.map(g => g.map(r => idle(meta, r)));
  for (const key of Object.keys(steady.flat()[0])) row(key, steady.map(g => g.map(v => v[key])));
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
