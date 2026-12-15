#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh

jobs=${JOBS-4}
[[ $jobs =~ ^0*[1-9][0-9]*$ ]] || { echo "JOBS must be a positive integer" >&2; exit 2; }
root=$build_dir/kernel
usage="Usage: tools/kernel.sh [--lepusfs|--lepusfs-disk]"
(( $# <= 1 )) || { echo "$usage" >&2; exit 2; }
case "${1-}" in
  '') tree=$root ;;
  --lepusfs) tree=$build_dir/lepusfs/kernel ;;
  --lepusfs-disk) tree=$build_dir/lepusfs-disk/kernel ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
src=$tree/linux-6.18
out=$tree/out
base=https://cdn.kernel.org/pub/linux/kernel/v6.x
archive=linux-6.18.tar.xz
patchfile=patch-6.18.67.xz
mkdir -p "$root/sources" "$out"
tools/lib/download.sh "$root/sources/$archive" \
  9106a4605da9e31ff17659d958782b815f9591ab308d03b0ee21aad6c7dced4b "$base/$archive"
tools/lib/download.sh "$root/sources/$patchfile" \
  1dc56099d73a57411cf6e783e88e9da88bb233170c10bd277a74c2d17c08ebe7 "$base/$patchfile"

if [[ ! -d $src ]]; then
  stage=$(mktemp -d "$tree/unpack.XXXXXXXX")
  trap 'rm -rf -- "$stage"' EXIT
  tar -xf "$root/sources/$archive" -C "$stage"
  xz -dc "$root/sources/$patchfile" | patch --batch --silent --fuzz=0 -p1 -d "$stage/linux-6.18"
  mv -T "$stage/linux-6.18" "$src"
fi
version=$(make -s -C "$src" kernelversion)
[[ $version == 6.18.67 ]] || { echo "Unexpected Linux version $version in $src" >&2; exit 1; }

kernel=(make -s -C "$src" ARCH=arm64 LLVM=1 O="$out"
        KBUILD_BUILD_USER=openlepus KBUILD_BUILD_HOST=virt
        KBUILD_BUILD_TIMESTAMP="2026-01-01 00:00:00 +0000" KBUILD_BUILD_VERSION=1)
config=$PWD/platform/boards/virt/linux.config
if [[ -n ${1-} ]]; then
  # ARM64 leaves ARCH_DRIVERS empty. Add a built-in only in the experiment tree.
  mkdir -p "$src/lepusfs"
  cp platform/linux/lepusfs/Kbuild "$src/lepusfs/"
  if [[ $1 == --lepusfs-disk ]]; then
    cp platform/linux/lepusfs/disk.h "$src/lepusfs/"
    cp platform/linux/lepusfs/disk.c "$src/lepusfs/vfs.c"
    cat "$config" platform/linux/lepusfs/disk.config > "$tree/disk.config"
    config=$tree/disk.config
  else
    cp platform/linux/lepusfs/vfs.c "$src/lepusfs/"
  fi
  cp "$tree/../core.o" "$src/lepusfs/core.o_shipped"
  kernel+=(ARCH_DRIVERS=lepusfs/)
fi
"${kernel[@]}" KCONFIG_ALLCONFIG="$config" allnoconfig
# Kconfig can silently drop options whose dependencies are missing.
while IFS= read -r option || [[ -n $option ]]; do
  if [[ $option == CONFIG_* ]] && ! grep -Fxq -- "$option" "$out/.config"; then
    echo "Missing kernel option $option" >&2
    exit 1
  fi
done < "$config"
"${kernel[@]}" -j"$jobs" Image
echo "Linux ARM64 image: $out/arch/arm64/boot/Image"
