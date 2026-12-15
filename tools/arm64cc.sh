#!/usr/bin/env bash
# Keep each argument from MoonBit intact. Only the link step needs musl's CRT.
set -euo pipefail
root=${OPENLEPUS_SYSROOT:?Expected the ARM64 build sysroot}
lib="$root/usr/lib/aarch64-linux-musl"
flags=(
  --target=aarch64-linux-musl "--sysroot=$root"
  -isystem "$root/usr/include/aarch64-linux-musl"
  -isystem "$root/usr/aarch64-linux-gnu/include"
  -mno-outline-atomics
)
for option in "$@"; do
  case "$option" in
    -c|-E|-S|-dumpmachine) exec clang "${flags[@]}" "$@" ;;
  esac
done
exec clang "${flags[@]}" -static -nostdlib -fuse-ld=lld "-L$lib" \
  "$lib/crt1.o" "$lib/crti.o" "$@" -lc \
  "$root/usr/lib/gcc-cross/aarch64-linux-gnu/12/libgcc.a" "$lib/crtn.o"
