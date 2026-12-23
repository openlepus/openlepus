// Only disposable wired guests. No packet bytes or tool output leave the lab.
import core from "./host/_build/js/debug/build/shared/shared.js";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { unlinkSync } from "node:fs";
import { tcpSummary } from "./tcp-summary.mjs";

const decode = ["-tt", "-nn", "-K", "-c", "96"];
const limit = 64 * 1024;

function loopback(port) {
  const args = [...decode, "-i", "lo", "-p", "-l", "--immediate-mode", "-s", "96",
    "ip and tcp and src host 127.0.0.1 and dst host 127.0.0.1 and port " + port];
  // Only the managed CI runner grants capture for this one ephemeral port.
  // A local test never attempts to elevate privileges.
  const hosted = process.env.GITHUB_ACTIONS === "true" && process.env.RUNNER_ENVIRONMENT === "github-hosted";
  const child = hosted ?
    spawn("sudo", ["-n", "/usr/bin/timeout", "-k", "1", "25", "/usr/bin/tcpdump", ...args],
      {stdio:["ignore", "pipe", "ignore"]}) :
    spawn("tcpdump", args, {stdio:["ignore", "pipe", "ignore"]});
  let output = "";
  child.on("error", () => {});
  const closed = new Promise(resolve => child.once("close", resolve));
  child.stdout.setEncoding("ascii").on("data", data => {
    if (output.length + data.length <= limit) output += data;
  });
  const timer = setTimeout(() => child.kill("SIGINT"), 25000);
  timer.unref();
  child.once("close", () => clearTimeout(timer));
  return async report => {
    clearTimeout(timer);
    child.kill("SIGINT");
    if (!report) return;
    // Drain any final FIN or RST already queued on the child's pipe.
    const deadline = new Promise(resolve => setTimeout(resolve, 250));
    await Promise.race([closed, deadline]);
    return output ? tcpSummary(output, port) : "unavailable";
  };
}

// Start before boot. Read the guest trace and unlink the private file before
// the browser can start. QEMU closes its open descriptor at guest teardown.
export function captureHttps(args, dir, port, mode) {
  if (!mode) return;
  assert(Number.isInteger(port));
  const capture = core.capture(dir, port, mode);
  const filter = core.capture_filter(capture);
  assert.notEqual(filter, "invalid");
  const file = dir + "/first.pcap";
  args.push("-object", filter);
  const host = mode === "both" ? loopback(port) : undefined;
  return async report => {
    if (!core.finish_capture(capture)) return;
    const local = await host?.(report);
    try {
      if (!report) return;
      const result = spawnSync("tcpdump", [...decode, "-r", file, "ip and tcp and port 443"],
        {encoding:"ascii", timeout:1500, maxBuffer:limit, stdio:["ignore", "pipe", "ignore"]});
      const lan = result.stdout ? tcpSummary(result.stdout, 443) : "unavailable";
      return "HTTPS TCP lan " + lan + (host ? " | loopback " + local : "");
    } finally {
      // The private guest directory is also removed at teardown.
      try { unlinkSync(file); } catch {}
    }
  };
}
