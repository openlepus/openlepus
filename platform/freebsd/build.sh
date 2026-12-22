#!/usr/bin/env bash
# Run at the repository root. No guest binaries are executed on the host.
set -euo pipefail
: "${MOON_HOME:?select the pinned nightly}"
: "${FREEBSD_SYSROOT:?point at the ARM64 sysroot containing usr/lib}"
grep -Fqx 'version = "1.0.0-rc2+5c9cb3262-nightly"' "$MOON_HOME/lib/core/moon.mod" || {
  echo "FreeBSD requires the pinned MoonBit nightly. See docs/development.md." >&2
  exit 1
}
test -f "$FREEBSD_SYSROOT/usr/lib/libc.a"
# Use the stock SDK bundle, independent of the private Linux raw_fd overlay.
unset MOON_TOOLCHAIN_ROOT
export OPENLEPUS_BUILD_DIR=_build
out=_build/freebsd
src=platform/freebsd
mkdir -p "$out"
rm -rf "$out/runtime" "$out/root"
bash "$src/stage.sh"
(cd "$out/work" && python3 ../../../platform/freebsd/compile.py)
bash "$src/runtime.sh"
mkdir -p "$out/root/www"
clang --target=aarch64-unknown-freebsd14.4 --sysroot="$FREEBSD_SYSROOT" \
  -O2 -Wall -Wextra -Werror -static -fuse-ld=lld -Wl,--gc-sections \
  "$src/guest.c" "$out/router.o" "$out"/runtime/*.o \
  -lthr -lm -lexecinfo -lutil -o "$out/root/router"
moon build apps/dashboard --target wasm-gc --target-dir _build
moon run apps/manager/build_pages --target llvm --target-dir _build
cp _build/pages/{router-en.html,router-zh-CN.html,style.css} \
  apps/dashboard/public/{bridge.js,transfer.js,gateway.webp,icons.svg,mark.webp} "$out/root/www/"
cp _build/wasm-gc/debug/build/openlepus/dashboard/dashboard.wasm "$out/root/www/web.wasm"
