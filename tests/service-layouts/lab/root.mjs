import { execFileSync } from "node:child_process";

export function packRoot(output, ...layers) {
  execFileSync("moon", ["run", "tools/rootfs.mbtx", "--", output, ...layers]);
  return output;
}

export function rootDisk(path) {
  return ["-device", "virtio-scsi-device,id=sysbus",
    "-drive", "if=none,format=raw,readonly=on,id=sysroot,file=" + path.replaceAll(",", ",,"),
    "-device", "scsi-hd,drive=sysroot,bus=sysbus.0"];
}
