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
: "${MOON_TOOLCHAIN_ROOT:?prepare the project LLVM toolchain first}"
export OPENLEPUS_BUILD_DIR=_build
out=_build/freebsd
src=platform/freebsd
mkdir -p "$out"
rm -rf "$out/runtime" "$out/root"
bash "$src/stage.sh"
(cd "$out/work"
 for pkg in apps/daemons/dhcpd apps/daemons/dnsd router; do
   python3 ../../../platform/freebsd/compile.py "$pkg"
 done)
bash "$src/runtime.sh"
mkdir -p "$out/root"/{run,www}
cp "$src"/lab/* "$out/root/"
for role in router dhcpd dnsd; do
  sources=("$src/workers.c")
  if [[ $role == router ]]; then sources=("$src/guest.c" "$src/ipc.c"); fi
  clang --target=aarch64-unknown-freebsd14.4 --sysroot="$FREEBSD_SYSROOT" \
    -O2 -Wall -Wextra -Werror -static -fuse-ld=lld -Wl,--gc-sections \
    -I"$MOON_HOME/include" -ffunction-sections -fdata-sections "${sources[@]}" "$out/$role.o" "$out"/runtime/*.o \
    -lthr -lm -lexecinfo -lutil -o "$out/root/$role"
done
moon build apps/dashboard --target wasm-gc --target-dir _build
moon run apps/manager/build_pages --target llvm --target-dir _build
cp _build/pages/{router-en.html,router-zh-CN.html,style.css} \
  apps/dashboard/public/{bridge.js,transfer.js,gateway.webp,icons.svg,mark.webp} "$out/root/www/"
cp _build/wasm-gc/debug/build/openlepus/dashboard/dashboard.wasm "$out/root/www/web.wasm"
