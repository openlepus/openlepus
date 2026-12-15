#!/usr/bin/env bash
# Host-only comparison. No bootloader, device access or flashable image.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
src=$build_dir/kernel/linux-6.18
fail() { echo "board-check: $*" >&2; exit 1; }
for tool in make clang ld.lld fdtget fdtoverlay; do
  command -v "$tool" >/dev/null || fail "missing $tool"
done
[[ -f $src/Makefile ]] || fail "prepare the pinned source with tools/kernel.sh first"
version=$(make -s -C "$src" kernelversion)
[[ $version == 6.18.67 ]] || fail "unexpected Linux version $version"
out=$(mktemp -d "$build_dir/boards.XXXXXXXX")
trap 'rm -rf -- "$out"' EXIT
kernel=(make -s -C "$src" ARCH=arm64 LLVM=1 O="$out")
one=mt7981b-openwrt-one
r3=mt7986a-bananapi-bpi-r3
r4=mt7988a-bananapi-bpi-r4
"${kernel[@]}" defconfig
"${kernel[@]}" -j4 "mediatek/$one.dtb" \
  "mediatek/$r3.dtb" "mediatek/$r3-sd.dtbo" \
  "mediatek/$r4.dtb" "mediatek/$r4-sd.dtbo"
cd "$out/arch/arm64/boot/dts/mediatek"

expect() {
  local actual
  actual=$(fdtget "$1" "$2" "$3")
  [[ $actual == "$4" ]] || fail "$1 $2 $3: expected '$4', got '$actual'"
}

report() {
  local tree=$1 model console alias path
  model=$(fdtget "$tree" / model)
  console=$(fdtget -d missing "$tree" /chosen stdout-path)
  echo "$model: stdout-path=$console"
  if [[ $console != missing ]]; then
    alias=${console%%:*}
    path=$(fdtget -d unresolved "$tree" /aliases "$alias")
    echo "  $alias -> $path"
  fi
}

check_sd() {
  local base=$1 id=$2 tree=$1-merged.dtb mmc switch ports port label
  expect "$base.dtb" / compatible "$id"
  expect "$base-sd.dtbo" / compatible "$id"
  mmc=$(fdtget "$base.dtb" /__symbols__ mmc0)
  expect "$base.dtb" "$mmc" status disabled
  fdtoverlay -i "$base.dtb" -o "$tree" "$base-sd.dtbo"
  expect "$tree" "$mmc" status okay
  expect "$tree" "$mmc" bus-width 4
  report "$tree"
  switch=$(fdtget "$tree" /__symbols__ switch)
  # A switch without a status property is available by default.
  [[ $(fdtget -d okay "$tree" "$switch" status) == okay ]] || fail "$base switch disabled"
  ports=$(fdtget -l "$tree" "$switch/ports")
  echo "  SD enabled, switch labels:"
  for port in $ports; do
    label=$(fdtget -d unlabeled "$tree" "$switch/ports/$port" label)
    echo "    $port $label"
  done
}

echo "Linux $version, device trees only"
expect "$one.dtb" / compatible "openwrt,one mediatek,mt7981b"
report "$one.dtb"
check_sd "$r3" "bananapi,bpi-r3 mediatek,mt7986a"
expect "$r3-merged.dtb" /chosen stdout-path serial0:115200n8
serial=$(fdtget "$r3-merged.dtb" /aliases serial0)
expect "$r3-merged.dtb" "$serial" status okay
wifi=$(fdtget "$r3-merged.dtb" /__symbols__ wifi)
expect "$r3-merged.dtb" "$wifi" status okay
expect "$r3-merged.dtb" "$wifi" compatible mediatek,mt7986-wmac
echo "  MT7986 WMAC node enabled"
check_sd "$r4" "bananapi,bpi-r4 mediatek,mt7988a"
