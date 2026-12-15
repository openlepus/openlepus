#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
out=$build_dir/efi
mkdir -p "$out"
home=${MOON_HOME:-$HOME/.moon}
core=$home/lib/core/_build/native/release/bundle
moonc build-package platform/efi/loader/boot.mbt -pkg boot -target native -std-path "$core" -o "$out/boot.core"
moonc link-core "$core/builtin/builtin.core" "$out/boot.core" -main boot -exported_functions boot -target native -o "$out/boot.c"
# No managed objects. Omit the hosted runtime initializer.
sed -i '/^void moonbit_init(/,/^}/d' "$out/boot.c"
tools/efi-headers.sh
for src in "$out/boot.c" platform/efi/loader/platform.c; do
  clang -target aarch64-windows-msvc -ffreestanding -fno-stack-protector -ffunction-sections -O2 \
    -DMOONBIT_NATIVE_NO_SYS_HEADER -I "$home/include" -I "$out/usr/include/efi" -I "$out/usr/include/efi/aarch64" \
    -c "$src" -o "$out/$(basename "$src" .c).obj"
done
lld-link /nodefaultlib /entry:efi_main /subsystem:efi_application /opt:ref /out:"$out/BOOTAA64.EFI" "$out/boot.obj" "$out/platform.obj"
