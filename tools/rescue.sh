#!/usr/bin/env bash
# Rebuild the isolated virt firmware from pinned sources. Never access a host disk device.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
root=$PWD
target=rescue
case ${1:-} in
  --direct) target=direct ;;
  --recovery) target=recovery; umask 077 ;;
  --media-test) target=media-test; umask 077 ;;
  "") ;;
  *) exit 2 ;;
esac
probe=${OPENLEPUS_RESCUE_PROBE:-0}
dhcp=${OPENLEPUS_RESCUE_DHCP:-0}
dns=${OPENLEPUS_RESCUE_DNS:-0}
metrics=${OPENLEPUS_RESCUE_METRICS:-0}
case "$dhcp" in
  0) ;;
  1)
    if [[ $target == media-test || $probe != 0 ]]; then
      echo "The isolated DHCP profile requires Web Rescue without the probe" >&2
      exit 2
    fi ;;
  *) echo "Expected 0 or 1 for OPENLEPUS_RESCUE_DHCP" >&2; exit 2 ;;
esac
case "$dns" in
  0) ;;
  1)
    if [[ $dhcp != 1 ]]; then
      echo "The local DNS profile requires OPENLEPUS_RESCUE_DHCP=1" >&2
      exit 2
    fi ;;
  *) echo "Expected 0 or 1 for OPENLEPUS_RESCUE_DNS" >&2; exit 2 ;;
esac
case "$probe:$metrics" in
  0:0) ;;
  1:0|0:1|1:1)
    if [[ $target == media-test ]]; then
      echo "Service probes and metrics require Web Rescue" >&2
      exit 2
    fi ;;
  *) echo "Expected 0 or 1 for OPENLEPUS_RESCUE_PROBE and OPENLEPUS_RESCUE_METRICS" >&2; exit 2 ;;
esac
image=$target
export CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}
cache=$build_dir/rescue-cache
mkdir -p "$cache"
out=$(mktemp -d "$build_dir/rescue-build.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
read -r uboot_digest uboot_url < tools/uboot.sha256
tools/lib/download.sh "$cache/u-boot.tar.gz" "$uboot_digest" "$uboot_url"
mkdir -p "$out"/{shared,lwip,u-boot,obj}
cp -r libs/model/{moon.mod,rescue} "$out/shared/"
tar -C "$out/u-boot" -xzf "$cache/u-boot.tar.gz" --strip-components=1
if [[ $probe == 1 ]]; then image+=-probe; fi
if [[ $dhcp == 1 ]]; then image+=-dhcp; fi
if [[ $dns == 1 ]]; then image+=-dns; fi
if [[ $metrics == 1 ]]; then image+=-metrics; fi
moon run tools/efi.mbtx -- payload "$out" "$target"
patch -d "$out/u-boot" -p1 < platform/uboot/rescue.patch
cd "$out/u-boot"
build=(make -s)
# Only the U-Boot C compiler uses this cache. The EFI payload, provisioning
# step, assembly that embeds the payload and final links run on every build.
if [[ -n ${OPENLEPUS_UBOOT_CCACHE:-} ]]; then
  export CCACHE_DIR=$OPENLEPUS_UBOOT_CCACHE CCACHE_BASEDIR=$PWD
  export CCACHE_COMPILERCHECK=content
  # Each build has a different temporary directory. Keep DWARF paths stable.
  build+=("CC=$root/tools/uboot-cc.sh" "KCFLAGS=-fdebug-prefix-map=$PWD=.")
fi
"${build[@]}" qemu_arm64_defconfig
if [[ $target == direct || $target == recovery ]]; then
  # The default Mbed TLS path bypasses U-Boot's ARMv8 SHA-256 transform.
  # Keep the unrolled C implementation for CPUs without SHA2 instructions.
  patch -p1 --fuzz=0 < "$root/platform/uboot/sha256.patch"
  scripts/config --disable SHA256_SMALLER
  cp "$root/platform/uboot/olmedia.c" cmd/
  echo 'obj-y += olmedia.o' >> cmd/Makefile
  cat "$root/platform/uboot/ab.env" >> board/emulation/qemu-arm/qemu-arm.env
  scripts/config --enable CMD_HASH --enable HASH_VERIFY --set-str BOOTCOMMAND 'run ol_scan' --set-val BOOTDELAY 0
else
  scripts/config --set-str BOOTCOMMAND 'bootefi rescue' --set-val BOOTDELAY 0
fi
"${build[@]}" olddefconfig
"${build[@]}" -j"${JOBS:-4}"
stat -c '%n %s bytes' cmd/rescue-snp.efi u-boot.bin
if [[ $target != media-test ]]; then
  mv cmd/rescue-snp.efi "$build_dir/$image.efi"
fi
mv u-boot.bin "$build_dir/$image.bin"
