#!/usr/bin/env bash
set -euo pipefail
"$OPENLEPUS_BUILD_DIR/kernel/out/usr/gen_init_cpio" -t 0 \
  -o "$OPENLEPUS_BUILD_DIR/kernel/initramfs.cpio" "$OPENLEPUS_BUILD_DIR/pages/initramfs.list"
moon run tools/arm64/rootfs.mbtx -- "$OPENLEPUS_BUILD_DIR/kernel/root.sqfs" "$OPENLEPUS_BUILD_DIR/kernel/initramfs.cpio"
stat -c '    %n %s bytes' "$OPENLEPUS_BUILD_DIR"/{kernel/out/arch/arm64/boot/Image,aarch64/init,aarch64/guest,kernel/root.sqfs} \
  | tee -a "$GITHUB_STEP_SUMMARY"
