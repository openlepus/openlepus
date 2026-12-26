// Build opt-in direct-boot controls from the same wired inputs. Only the
// final local boot image gets the disposable identity and serial observer.
import { packRoot } from "./lab/root.mjs";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, readFileSync as read, writeFileSync as write } from "node:fs";
import { buildPath } from "./lab/artifacts.mjs";
import { sha as hash } from "./lab/public-archive.mjs";
import { daemons, layouts, providers } from "./roles.mjs";

process.umask(0o077);
const programs = buildPath("aarch64/layouts");
const base = read(buildPath("wired/list"), "utf8").trimEnd().split("\n");
const common = base.filter(line => !/^file \/(router|network|sbin\/init) /.test(line));
assert.equal(common.length + 3, base.length);
assert(base.some(line => /^file \/sbin\/init \S+ 0755 0 0 \/init$/.test(line)));
const controls = {
  separate:{network:"network", manager:"manager", dhcp:"dhcp", dns:"dns"},
  family:{network:"net", manager:"system", dhcp:"net", dns:"net"},
  single:{network:"single", manager:"single", dhcp:"single", dns:"single"},
};

function archive(out, name, lines) {
  const list = out + "/" + name + ".list";
  const file = out + "/" + name + ".cpio";
  write(list, lines.join("\n") + "\n");
  execFileSync(buildPath("kernel/out/usr/gen_init_cpio"), ["-t","0","-o",file,list], {
    env:{...process.env, OPENLEPUS_BUILD_DIR:buildPath(), LAB_ROOT:buildPath(),
      ROLE_ELFS:programs, LAYOUT_DIR:out},
  });
  return read(file);
}

const args = process.argv.slice(2);
assert(args.length === 0 || (args.length === 1 && args[0] === "--native"));
if (args.length) {
  // The guest build already linked apps/network/providers for maintenance.
  copyFileSync(buildPath("aarch64/lepus-maintenance"), programs + "/providers");
}
const builds = args.length ? [{layout:"single", services:"native", ...providers.native}] : [
  ...layouts.map(layout => ({layout, archive:layout})),
  ...Object.entries(providers).map(([services, spec]) => ({layout:"single", services, ...spec})),
];
for (const {layout, archive:profile, services, workers} of builds) {
  const roles = services ? Object.fromEntries(["network","manager","ntp",...workers].map(r => [r,"providers"])) :
    controls[layout.split("-")[0]];
  const direct = layout.endsWith("-init");
  const out = buildPath("layouts", profile);
  mkdirSync(out, {recursive:true});
  write(out + "/layout", layout + "\n");
  const entries = [...common,
    "file /etc/lepus-layout ${LAYOUT_DIR}/layout 0444 0 0",
    "file /init ${ROLE_ELFS}/init 0755 0 0"];
  const manifest = {};
  const installed = new Set(["/init"]);
  for (const [role, binary] of Object.entries({init:"init", ...roles, https:roles.manager})) {
    const name = binary === "system" ? "manager" : binary;
    const program = daemons[binary] ?? binary;
    const path = role === "init" ? "/init" : services || binary === "single" ? "/sbin/lepus" : "/sbin/lepus-" + program;
    if (!installed.has(path)) {
      entries.push("file " + path + " ${ROLE_ELFS}/" + name + " 0755 0 0");
      installed.add(path);
    }
    const worker = ["dhcp","dns","ntp"].includes(role);
    manifest[role] = {
      path, argv:role === "init" ? [path] : [path, daemons[role] ?? role],
      parent:role === "https" || (worker && !direct) ? "network" : role === "init" ? null : "init",
      fixture:worker && !services, sha256:hash(read(programs + "/" + name)),
    };
  }
  manifest.https.argv.push("10.42.0.1");
  if (services) {
    manifest.ntp.argv.push("--pid-file=/run/ntp.pid", "10.42.0.1", "-");
    // Each enabled worker receives the wired guest's initial configuration.
    manifest.dhcp?.argv.push("--pid-file=/run/dhcp.pid", "eth0", "10.42.0.1",
      "255.255.255.0", "10.42.0.100", "10.42.0.150");
    manifest.dns?.argv.push("--pid-file=/run/dns.pid", "eth0", "10.42.0.1",
      "board", "192.0.2.1", "eth1");
  }
  const root = archive(out, "root", entries);
  const observer = archive(out, "observer", ["file /observer ${ROLE_ELFS}/observer 0755 0 0"]);
  packRoot(out + "/root.sqfs", out + "/root.cpio", buildPath("wired/identity.cpio"), out + "/observer.cpio");
  const inputs = {
    layout, services, roles:manifest, root:hash(root), observer:hash(observer),
    kernel:hash(read(buildPath("kernel/out/arch/arm64/boot/Image"))),
  };
  write(out + "/manifest.json", JSON.stringify(inputs, null, 2) + "\n");
  console.log(JSON.stringify(inputs));
}
