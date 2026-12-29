#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  virt) root="$OPENLEPUS_BUILD_DIR/kernel/out"; args=() ;;
  bpi-r3) root="$OPENLEPUS_BUILD_DIR/bpi-r3/kernel/out"; args=(bpi-r3) ;;
  *) exit 2 ;;
esac
if [[ $2 != hit ]]; then
  bash .github/ci/ubuntu-apt.sh add kernel
  JOBS=$(nproc) moon run tools/build.mbtx -- kernel "${args[@]}"
  echo "$1 kernel build including source preparation took ${SECONDS}s." >> "$GITHUB_STEP_SUMMARY"
fi

cd "$root"
test -s arch/arm64/boot/Image
test -x usr/gen_init_cpio
test -s .config
if [[ $1 == bpi-r3 ]]; then
  dtb=arch/arm64/boot/dts/mediatek/mt7986a-bananapi-bpi-r3-sd.dtb
  test "$(od -An -t x1 -j 56 -N 4 arch/arm64/boot/Image | tr -d ' ')" = 41524d64
  grep -qx 'CONFIG_ARCH_MEDIATEK=y' .config
  grep -qx 'CONFIG_NET_DSA_MT7530_MDIO=y' .config
  test "$(fdtget "$dtb" / compatible)" = "bananapi,bpi-r3 mediatek,mt7986a"
  mmc=$(fdtget "$dtb" /__symbols__ mmc0)
  test "$(fdtget "$dtb" "$mmc" status)" = okay
  test "$(fdtget "$dtb" "$mmc" bus-width)" = 4
  fdtget "$dtb" "$mmc" cap-sd-highspeed
  test "$(fdtget -d absent "$dtb" "$mmc" non-removable)" = absent
  test "$(fdtget -d absent "$dtb" "$mmc" no-sd)" = absent
fi
echo "$1 kernel cache $2" | tee -a "$GITHUB_STEP_SUMMARY"
