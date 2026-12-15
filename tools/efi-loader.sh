#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
out=$build_dir/efi
mkdir -p "$out"
home=${MOON_HOME:-$HOME/.moon}
core=$home/lib/core/_build/llvm/release/bundle
moonc build-package platform/efi/loader/boot.mbt -pkg boot -target llvm \
  -i "$core/builtin/builtin.mi:moonbitlang/core/builtin" \
  -i "$core/prelude/prelude.mi:prelude" -o "$out/boot.core"
moonc link-core "$core/builtin/builtin.core" "$out/boot.core" -main boot -exported_functions boot \
  -target llvm -llvm-target aarch64-pc-windows-msvc -llvm-opt z -emit-llvm-ir -o "$out/boot.bc"
# Keep only the freestanding entry and its callees. The loader uses no heap,
# so any reference to the hosted runtime must fail the final link.
llvm-extract --func=boot --recursive "$out/boot.bc" -o "$out/entry.bc"
llc -filetype=obj -O2 "$out/entry.bc" -o "$out/boot.obj"
tools/efi-headers.sh
clang -target aarch64-windows-msvc -ffreestanding -fno-stack-protector -ffunction-sections -O2 \
  -I "$out/usr/include/efi" -I "$out/usr/include/efi/aarch64" \
  -c platform/efi/loader/platform.c -o "$out/platform.obj"
lld-link /nodefaultlib /entry:efi_main /subsystem:efi_application /opt:ref /out:"$out/BOOTAA64.EFI" "$out/boot.obj" "$out/platform.obj"
