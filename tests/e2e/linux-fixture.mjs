import assert from "node:assert/strict";
import {spawnSync} from "node:child_process";
import {writeFile} from "node:fs/promises";
import {buildPath} from "./artifacts.mjs";
import {ownGuest, withGuestDirectory} from "./guest-process.mjs";

export function linuxFixture(t, {name, append, network, marker, connect}) {
  return withGuestDirectory(name, async dir => {
    const list = dir + "/files", archive = dir + "/boot.cpio";
    await writeFile(list, [
      "dir /dev 0755 0 0", "nod /dev/console 0600 0 0 c 5 1", "dir /proc 0755 0 0",
      `file /init ${buildPath("aarch64/" + name + "-fixture")} 0755 0 0`, "",
    ].join("\n"));
    const packed = spawnSync(buildPath("kernel/out/usr/gen_init_cpio"), ["-o", archive, list],
      {encoding:"utf8", timeout:10000});
    assert.equal(packed.status, 0, packed.error?.message ?? packed.stderr);
    const guest = ownGuest(t, [
      "-machine", "virt,accel=tcg", "-cpu", "cortex-a57", "-m", "256M", "-smp", "1",
      "-nodefaults", "-no-user-config", "-display", "none", "-monitor", "none", "-serial", "stdio", "-no-reboot",
      "-kernel", buildPath("kernel/out/arch/arm64/boot/Image"), "-initrd", archive,
      "-append", "console=ttyAMA0 rdinit=/init " + append, ...network(dir),
    ], {stderr:"pipe", timeout:30000});
    let output = "";
    for (const stream of [guest.vm.stdout, guest.vm.stderr]) stream.on("data", chunk => {
      output = (output + chunk).slice(-65536);
      if (output.includes(marker)) guest.stop();
    });
    try {
      const peer = await connect?.(dir, guest.vm);
      await guest.finish();
      assert(output.includes(marker), "missing " + marker);
      return {output, peer};
    } catch (error) {
      await guest.stop();
      t.diagnostic(output);
      throw error;
    }
  });
}
