import assert from "node:assert/strict";
import { daemons, providers } from "../service-layouts/roles.mjs";

export const profiles = {A: "combined", B: "split", C: "dhcp", D: "dns", E: "native"};
export const overlays = profile => providers[profile]?.workers ?? [];
const dnsmasq = "/usr/sbin/dnsmasq";
export const workerName = role => "lepus-" + daemons[role];
const binary = role => "/usr/sbin/" + workerName(role);
const workers = [dnsmasq, binary("dhcp"), binary("dns")];

// DHCP range = 1, DNS record = 2, --port=0 disables DNS on split dnsmasq = 4.
// The combined PID and the shared dnsmasq ELF are each counted only once.
export function roles(profile) {
  assert(Object.values(profiles).includes(profile));
  if (profile === "combined") return [{role: "combined", exe: dnsmasq, flags: 3}];
  const native = overlays(profile);
  return ["dhcp", "dns"].map(role => ({
    role, exe: native.includes(role) ? binary(role) : dnsmasq,
    flags: role === "dns" ? 2 : native.includes(role) ? 1 : 5
  }));
}

export function verify(frame, profile, expected) {
  const {processes, pidfiles} = frame;
  assert.equal(new Set(processes.map(p => p.pid)).size, processes.length, "duplicate PID");
  const one = exe => {
    const matches = processes.filter(p => p.exe === exe);
    assert.equal(matches.length, 1, exe);
    return matches[0];
  };
  const init = one("/init"), owner = one("/network");
  assert.equal(init.pid, 1);
  assert.equal(owner.parent, 1);
  // The observer distinguishes the bare manager command (0) from HTTPS (8).
  const routers = processes.filter(p => p.exe === "/router");
  assert.equal(routers.length, 2, "expected one manager and one HTTPS worker");
  const manager = routers.find(p => p.flags === 0);
  const https = routers.find(p => p.flags === 8);
  assert(manager && https, "unexpected /router commands");
  assert.equal(manager.parent, 1);
  assert(https.pid > 1 && https.born > 0, "HTTPS PID missing");
  assert.equal(https.pid, pidfiles.https, "HTTPS PID file");
  assert.equal(https.parent, owner.pid, "HTTPS parent");
  assert(!processes.some(p => p.exe === "/usr/sbin/nginx"), "unexpected nginx");
  const seen = processes.filter(p => workers.includes(p.exe));
  const plan = roles(profile);
  assert.equal(seen.length, plan.length, "unexpected provider count");
  assert(!processes.some(p => p.exe === "/sbin/lepus"), "expected separate executables");
  if (profile === "combined") assert.equal(pidfiles.dhcp, 0);
  else assert.notEqual(pidfiles.dhcp, pidfiles.dns, "reused provider PID");
  for (const {role, exe, flags} of plan) {
    const pid = pidfiles[role === "combined" ? "dns" : role];
    const worker = seen.find(p => p.pid === pid);
    assert(worker && worker.pid > 1 && worker.born > 0, role + " PID missing");
    assert.equal(worker.exe, exe, role + " executable");
    assert.equal(worker.parent, exe === dnsmasq ? 1 : owner.pid, role + " parent");
    assert.equal(worker.flags, flags, role + " command");
    if (flags & 1) assert.equal("10.42.0." + worker.last, expected, "effective DHCP pool");
    worker.role = role;
  }
  const services = [init, owner, manager, https, ...seen];
  for (const p of [...services, one("/x3")])
    assert(p.pss_kib > 0 && p.main_vcs >= 0 && p.ticks >= 0 && p.argv_bytes > 0, p.exe + " sample");
  frame.servicePssKiB = services.reduce((a, p) => a + p.pss_kib, 0);
  frame.serviceCount = services.length;
  assert(frame.mem.available_kib > 0 && frame.sys.hz > 0);
}
