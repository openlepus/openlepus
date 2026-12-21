import assert from "node:assert/strict";
import {spawn, spawnSync} from "node:child_process";
import {access, mkdtemp, rm, writeFile} from "node:fs/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {upstreamDhcp} from "./dhcp-upstream.mjs";

for (const scenario of ["broadcast", "unicast", "rebind"]) test(`native DHCP client handles ${scenario} on an isolated ARM64 link`, {timeout:45000}, async t => {
  const unicast = scenario !== "broadcast", rebind = scenario === "rebind";
  const dir = await mkdtemp("/tmp/openlepus-dhcpclient-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const list = dir + "/files", archive = dir + "/boot.cpio";
  await writeFile(list, [
    "dir /dev 0755 0 0", "nod /dev/console 0600 0 0 c 5 1", "dir /proc 0755 0 0",
    `file /init ${buildPath("aarch64/dhcpclient-fixture")} 0755 0 0`, "",
  ].join("\n"));
  const packed = spawnSync(buildPath("kernel/out/usr/gen_init_cpio"), ["-o", archive, list], {encoding:"utf8"});
  assert.equal(packed.status, 0, packed.stderr);
  const qemu = spawn("qemu-system-aarch64", [
    "-machine", "virt,accel=tcg", "-cpu", "cortex-a57", "-m", "256M", "-smp", "1",
    "-nodefaults", "-no-user-config", "-display", "none", "-monitor", "none", "-serial", "stdio", "-no-reboot",
    "-kernel", buildPath("kernel/out/arch/arm64/boot/Image"), "-initrd", archive,
    "-append", `console=ttyAMA0 rdinit=/init OPENLEPUS_DHCP_FIXTURE=1${rebind ? " OPENLEPUS_DHCP_REBIND=1" : ""}`,
    "-netdev", unicast ? `stream,id=isolated,server=on,addr.type=unix,addr.path=${dir}/wan` : "user,id=isolated,restrict=on",
    "-device", "virtio-net-device,netdev=isolated,mac=52:54:00:12:34:56",
  ], {stdio:["ignore", "pipe", "pipe"]});
  let output = "";
  const completed = new Promise((resolve, reject) => {
    qemu.once("error", reject);
    qemu.once("close", () => resolve());
    for (const stream of [qemu.stdout, qemu.stderr]) stream.on("data", chunk => {
      output = (output + chunk).slice(-65536);
      if (output.includes("DHCP CLIENT: PASS")) qemu.kill("SIGTERM");
    });
  });
  const timer = setTimeout(() => qemu.kill("SIGTERM"), 30000);
  try {
    if (unicast) {
      for (let i=0; i<500; i++) {
        try { await access(dir + "/wan"); break; }
        catch (error) { if (error.code !== "ENOENT" || i === 499) throw error; }
        await new Promise(resolve => setTimeout(resolve, 10));
      }
      const peer = await upstreamDhcp(t, dir + "/wan", {unicast:true, echo:rebind, rebind});
      await completed;
      assert.match(output, /DHCP CLIENT: PASS/, output);
      assert.equal(peer.acks, rebind ? 3 : 1, `independent upstream received REQUESTs\n${output}`);
      if (rebind) {
        assert.match(output, /DHCP CLIENT: WALL JUMP/, output);
        assert(peer.renewals > 0, `independent upstream ignored unicast renewal\n${output}`);
        assert(peer.rebindings > 0, `independent upstream received broadcast rebinding\n${output}`);
        assert.equal(peer.replacementRenewals, 1, "replacement must accept the next unicast renewal");
        assert.match(output, /DHCP CLIENT: REBOUND/, output);
      }
    } else await completed;
  } finally { clearTimeout(timer); qemu.kill("SIGTERM"); }
  assert.match(output, /DHCP CLIENT: PASS/, output);
});
