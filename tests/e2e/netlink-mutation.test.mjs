import assert from "node:assert/strict";
import {spawn, spawnSync} from "node:child_process";
import {mkdtemp, rm, writeFile} from "node:fs/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";

test("typed netlink writes and observes an isolated ARM64 guest interface", {timeout:45000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-netlink-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const list = dir + "/files", archive = dir + "/boot.cpio";
  const program = buildPath("aarch64/netlink-fixture");
  await writeFile(list, [
    "dir /dev 0755 0 0",
    "nod /dev/console 0600 0 0 c 5 1",
    "dir /proc 0755 0 0",
    `file /init ${program} 0755 0 0`,
    "",
  ].join("\n"));
  const packed = spawnSync(buildPath("kernel/out/usr/gen_init_cpio"), ["-o", archive, list], {encoding:"utf8"});
  assert.equal(packed.status, 0, packed.stderr);
  const qemu = spawn("qemu-system-aarch64", [
    "-machine", "virt,accel=tcg", "-cpu", "cortex-a57", "-m", "256M", "-smp", "1",
    "-nodefaults", "-no-user-config", "-display", "none", "-monitor", "none", "-serial", "stdio", "-no-reboot",
    "-kernel", buildPath("kernel/out/arch/arm64/boot/Image"), "-initrd", archive,
    "-append", "console=ttyAMA0 rdinit=/init OPENLEPUS_NETLINK_FIXTURE=1",
    "-netdev", "user,id=isolated,restrict=on", "-device", "virtio-net-device,netdev=isolated",
    "-netdev", "user,id=other,restrict=on", "-device", "virtio-net-device,netdev=other",
  ], {stdio:["ignore", "pipe", "pipe"]});
  let output = "";
  const completed = new Promise((resolve, reject) => {
    qemu.once("error", reject);
    qemu.once("close", () => resolve());
    for (const stream of [qemu.stdout, qemu.stderr]) stream.on("data", chunk => {
      output = (output + chunk).slice(-65536);
      if (output.includes("NETLINK MUTATION: PASS")) qemu.kill("SIGTERM");
    });
  });
  const timer = setTimeout(() => qemu.kill("SIGTERM"), 30000);
  try {
    await completed;
  } finally {
    clearTimeout(timer);
    qemu.kill("SIGTERM");
  }
  assert.match(output, /NETLINK MUTATION: PASS/, output);
});
