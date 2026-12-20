import { stages } from "./forwarding-trace.mjs";

function cell(samples) {
  const values = samples.filter(Number.isFinite).sort((a, b) => a - b);
  if (!values.length) return "—";
  if (samples.length === 1) return String(values[0]);
  const rank = p => values[Math.ceil(values.length * p) - 1];
  const count = values.length === samples.length ? "" : ` (${values.length}/${samples.length})`;
  return `${rank(0.5)} / ${rank(0.95)}${count}`;
}

export function forwardingSummary(path, rows, profile = path) {
  const groups = ["cold", "warm"].map(phase =>
    rows.filter(row => row.phase === phase).map(row => row.times));
  const lines = [
    `### Wired forwarding in ms · ${profile}`,
    "",
    `Cold starts (n=${groups[0].length}) use QEMU launch. Warm starts (n=${groups[1].length}) start when a software restart is requested.`,
    "The fixed-address client checks a translated round trip every 50 ms. Δ starts at the latest listed prerequisite. A dash indicates missing or out-of-order evidence.",
  ];
  if (groups.some(group => group.length > 1)) {
    lines.push("Repeated samples show nearest-rank p50 / p95. Parentheses give partial sample counts. With fewer than 20 samples, p95 is the maximum.");
  }
  lines.push("", "| Milestone | Δ from | Cold | Cold Δ | Warm | Warm Δ |",
    "| --- | --- | ---: | ---: | ---: | ---: |");
  for (const [name, ...before] of stages(path)) {
    const cells = [name, before.join(", ") || "start"];
    for (const group of groups) {
      cells.push(cell(group.map(times => times.get(name))));
      // Compute each interval within one boot before taking percentiles.
      cells.push(cell(group.map(times => {
        const start = Math.max(0, ...before.map(key => times.get(key)));
        const delta = times.get(name) - start;
        return delta >= 0 ? delta : undefined;
      })));
    }
    lines.push("| " + cells.join(" | ") + " |");
  }
  return lines.join("\n") + "\n\n";
}
