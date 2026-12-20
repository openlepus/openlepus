import assert from "node:assert/strict";
import {execFileSync, spawn} from "node:child_process";
import {once} from "node:events";
import {mkdtemp, rm, writeFile} from "node:fs/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {disk} from "./rescue-media.mjs";

const cases = [
  ["blank", false, false, "unverified"],
  ["blank", false, true, "blank"],
  ["middle", false, false, "unverified"],
  ["middle", false, true, "unsupported"],
  ["recognized", false, false, "recognized"],
  ["damaged", false, false, "damaged"],
  ["incomplete", true, false, "incomplete"],
  ["small", false, false, "unsupported"],
];

for (const [kind, interactive, full, expected] of cases) {
  test(`ARM64 Linux read-only media probe: ${kind}, interactive=${interactive}, full=${full}`, {timeout:180000}, async t => {
    const dir = await mkdtemp("/tmp/openlepus-media-probe-");
    let vm, closed;
    t.after(async () => {
      if (vm && vm.exitCode === null) {
        vm.kill("SIGKILL");
        await closed.catch(() => {});
      }
      await rm(dir, {recursive:true, force:true});
    });
    const image = dir + "/disk.img";
    await disk(image, kind);
    const list = "dir /dev 0755 0 0\nnod /dev/console 0600 0 0 c 5 1\nnod /dev/null 0666 0 0 c 1 3\nfile /init ${MEDIA_PROBE_FIXTURE} 0755 0 0\n";
    const archive = execFileSync(buildPath("kernel/out/usr/gen_init_cpio"), ["-t", "0", "-"], {
      input:list, env:{...process.env, MEDIA_PROBE_FIXTURE:buildPath("aarch64/media-probe-init")},
    });
    await writeFile(dir + "/init.cpio", archive);
    const args = ["-machine", "virt,acpi=off", "-cpu", "cortex-a57", "-accel", "tcg", "-m", "512",
      "-nodefaults", "-no-user-config", "-display", "none", "-serial", "stdio", "-monitor", "none", "-no-reboot",
      "-kernel", buildPath("kernel/out/arch/arm64/boot/Image"), "-initrd", dir + "/init.cpio",
      "-append", `quiet console=ttyAMA0 rdinit=/init OPENLEPUS_MEDIA_INTERACTIVE=${Number(interactive)} OPENLEPUS_MEDIA_FULL=${Number(full)}`,
      "-drive", `if=none,id=disk,file=${image},format=raw,readonly=on`, "-device", "virtio-blk-device,drive=disk"];
    vm = spawn("qemu-system-aarch64", args, {stdio:["ignore", "pipe", "pipe"]});
    closed = once(vm, "close");
    let output = "";
    const append = bytes => { output = (output + bytes.toString()).slice(-65536); };
    vm.stdout.on("data", append);
    vm.stderr.on("data", append);
    const [code] = await closed;
    assert.equal(code, 0, output.slice(-2000));
    assert.match(output, new RegExp(`MEDIA-PROBE:${expected}\\r?\\n`));
    assert.doesNotMatch(output, /MEDIA-PROBE:fixture-open-failed|Kernel panic/);
  });
}
