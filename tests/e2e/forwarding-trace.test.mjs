import assert from "node:assert/strict";
import test from "node:test";
import { ForwardingTrace, stages } from "./forwarding-trace.mjs";

test("only a fresh client recovery proves forwarding, independently of service startup", () => {
  const trace = new ForwardingTrace();
  trace.observe("client", "forwarding down 1", 50);
  trace.begin("cold", 100);
  trace.observe("client", "init: ready pid=1", 105);
  trace.observe("router", "init: ready pid=1", 130);
  trace.observe("router", "startup forwarding-enabled", 200);
  trace.observe("router", "startup forwarded", 201);
  trace.observe("upstream", "forwarding up 2", 202);
  trace.observe("client", "forwarding up 1", 203);
  trace.observe("client", "probe source=192.0.2.2", 204);
  assert.deepEqual([...trace.times], [["pid1", 30], ["forwarding-enabled", 100]]);
  trace.observe("client", "forwarding up 3", 209);
  assert(trace.connected);
  trace.observe("client", "forwarding down 5", 214);
  assert(!trace.connected);
  trace.observe("client", "forwarding up 7", 235);
  assert(trace.connected);
  trace.observe("router", "routing ready wan=eth1 lan=eth0", 260);
  assert.equal(trace.times.get("forwarded"), 109);
  assert.equal(trace.times.get("routing"), 160);
});

test("reboot needs a new loss and a newer reply after the new init", () => {
  const trace = new ForwardingTrace();
  trace.observe("client", "forwarding down 1", 0);
  trace.begin("cold", 5);
  trace.observe("router", "init: ready pid=1", 10);
  trace.observe("client", "forwarding up 25", 100);
  const cold = trace.times;
  trace.begin("warm", 200);
  trace.observe("client", "forwarding down 26", 202);
  trace.observe("client", "forwarding up 27", 205);
  trace.observe("router", "init: ready pid=1", 250);
  trace.observe("client", "forwarding up 28", 251);
  trace.observe("client", "forwarding down 29", 259);
  trace.observe("client", "forwarding up 25", 261);
  trace.observe("router", "routing ready wan=eth1 lan=eth0", 270);
  assert.equal(trace.times.has("forwarded"), false);
  trace.observe("client", "forwarding up 30", 280);
  assert.equal(trace.times.get("forwarded"), 80);
  assert.equal(cold.get("forwarded"), 95);
});

test("the three paths require only the firmware milestones they can observe", () => {
  for (const [path, lines] of [
    ["Direct Linux", []],
    ["EFI", ["OpenLepus EFI: selected slot A", "OpenLepus EFI: kernel read", "OpenLepus EFI: Linux EFI stub"]],
    ["Direct EFI", ["OpenLepus EFI: checking slot A trial=0", "OpenLepus EFI: kernel read",
      "OpenLepus EFI: kernel verified", "OpenLepus EFI: archive read", "OpenLepus EFI: archive verified",
      "OpenLepus EFI: start slot A trial=0"]],
  ]) {
    const trace = new ForwardingTrace();
    trace.begin("cold", 0);
    lines.push("Booting Linux on physical CPU 0");
    lines.forEach((line, i) => trace.observe("router", line, i));
    const names = stages(path).map(([name]) => name);
    assert.deepEqual([...trace.times.keys()], names.slice(0, names.indexOf("linux") + 1));
  }
});
