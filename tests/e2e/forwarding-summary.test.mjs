import assert from "node:assert/strict";
import test from "node:test";
import { forwardingSummary } from "./forwarding-summary.mjs";

function boot(marks, phase = "cold") {
  return { phase, times: new Map(Object.entries(marks)) };
}

test("forwarding can precede the checkpoint even when the HTTPS branch finishes last", () => {
  const report = forwardingSummary("Direct EFI", [
    boot({ slot: 10, "archive-verified": 45, handoff: 50, ports: 130, settings: 115, wan: 145,
      route: 150, lan: 140, policy: 148, "forwarding-enabled": 151,
      forwarded: 155, "dhcp-dns": 152, https: 183, routing: 190 }),
    boot({ slot: 20, "archive-verified": 62, handoff: 65, "forwarding-enabled": 130, routing: 144, forwarded: 155 }, "warm"),
  ]);
  assert.ok(report.includes("| slot | start | 10 | 10 | 20 | 20 |"));
  assert.ok(report.includes("| handoff | archive-verified | 50 | 5 | 65 | 3 |"));
  assert.ok(report.includes("| wan | ports, settings | 145 | 15 | — | — |"));
  assert.ok(report.includes("| forwarded | forwarding-enabled | 155 | 4 | 155 | 25 |"));
  assert.ok(report.includes("| routing | forwarding-enabled, dhcp-dns, https | 190 | 7 | 144 | — |"));
  assert.doesNotMatch(report, /p95/);
});

test("missing or reversed milestones leave a gap while a measured zero is retained", () => {
  const report = forwardingSummary("Linux", [
    boot({ linux: 50, pid1: 120, owner: 120, "forwarding-enabled": 150, forwarded: 149 }),
  ]);
  assert.ok(report.includes("| linux | start | 50 | 50 | — | — |"));
  assert.ok(report.includes("| owner | pid1 | 120 | 0 | — | — |"));
  assert.ok(report.includes("| forwarded | forwarding-enabled | 149 | — | — | — |"));
});

test("nearest ranks use per-boot intervals and report partial sample sizes", () => {
  const report = forwardingSummary("EFI", [
    boot({ "forwarding-enabled": 100, forwarded: 150 }),
    boot({ "forwarding-enabled": 190, forwarded: 191, slot: 20 }),
    boot({ "forwarding-enabled": 230, forwarded: 240, slot: 30 }),
  ]);
  assert.match(report, /Cold starts \(n=3\)/);
  assert.match(report, /nearest-rank p50 \/ p95/);
  assert.ok(report.includes("| forwarded | forwarding-enabled | 191 / 240 | 10 / 50 | — | — |"));
  assert.ok(report.includes("| slot | start | 20 / 30 (2/3) | 20 / 30 (2/3) | — | — |"));
});

test("the twentieth sample separates p95 from the maximum", () => {
  const runs = Array.from({ length: 20 }, (_, i) => boot({ slot: 20 - i }, "warm"));
  assert.ok(forwardingSummary("Direct EFI", runs).includes("| slot | start | — | — | 10 / 19 | 10 / 19 |"));
});
