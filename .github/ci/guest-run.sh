#!/usr/bin/env bash
set -euo pipefail
# Run after the kernel, programs and pages have been restored or built.
export SUITE=${1:?expected a guest suite}
ci=$(dirname "$0")
case "$SUITE" in
  smoke|native|services|first-https|network) groups=(linux) ;;
  efi|boot|media|media-checks|install) groups=(media) ;;
  all) groups=(linux media) ;;
  *) echo "Unknown guest suite: $SUITE" >&2; exit 2 ;;
esac

"$OPENLEPUS_BUILD_DIR/kernel/out/usr/gen_init_cpio" -t 0 \
  -o "$OPENLEPUS_BUILD_DIR/kernel/initramfs.cpio" "$OPENLEPUS_BUILD_DIR/pages/initramfs.list"
moon run tools/rootfs.mbtx -- "$OPENLEPUS_BUILD_DIR/kernel/root.sqfs" "$OPENLEPUS_BUILD_DIR/kernel/initramfs.cpio"
stat -c '    %n %s bytes' "$OPENLEPUS_BUILD_DIR"/{kernel/out/arch/arm64/boot/Image,aarch64/init,aarch64/guest,kernel/root.sqfs} \
  | tee -a "$GITHUB_STEP_SUMMARY"

# The device check must precede the reference lab, including on clean builds.
case "$SUITE" in
  smoke|native|all)
    moon run tools/image.mbtx -- device
    OPENLEPUS_HTTPS_CAPTURE=both PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH" moon run tools/e2e.mbtx -- embedded-lan ;;
esac
moon run tools/image.mbtx -- lab

for group in "${groups[@]}"; do
  echo "::group::$SUITE / $group"
  bash "$ci/guest-$group.sh"
  echo "::endgroup::"
done
