#!/usr/bin/env bash
# Run at the repository root. No guest binaries are executed on the host.
set -euo pipefail

# Replay only compiler steps from the pinned Moon CLI. GNU xargs decodes
# quoted words without evaluating the plan as shell code.
compile_package() {
  local pkg=$1 line i output linked=false
  local -a args
  moon build "$pkg" --target llvm --dry-run >_build/freebsd.plan
  while IFS= read -r line; do
    case "$line" in
      "moonc build-package "*|"moonc link-core "*) ;;
      *) continue ;;
    esac
    xargs -r printf '%s\0' <<<"$line" >_build/freebsd.args
    mapfile -d '' -t args <_build/freebsd.args
    output=
    for i in "${!args[@]}"; do
      case ${args[i]} in
        -o) output=$((i + 1)) ;;
        -all-pkgs) args[i+1]=_build/llvm/debug/check/all_pkgs.json ;;
        *) args[i]=${args[i]//'$MOON_TOOLCHAIN_ROOT'/"$MOON_TOOLCHAIN_ROOT"}
           args[i]=${args[i]//'$MOON_HOME'/"$MOON_HOME"} ;;
      esac
    done
    : "${output:?missing moonc output flag}"
    if [[ ${args[1]} == link-core ]]; then
      args[output]="../${pkg##*/}.o"
      args+=(-llvm-target aarch64-unknown-freebsd14.4 -llvm-opt 2)
      linked=true
    else
      mkdir -p "$(dirname "${args[output]}")"
    fi
    "${args[@]}"
  done <_build/freebsd.plan
  if [[ $linked != true ]]; then
    echo "Missing LLVM link step for $pkg" >&2
    exit 1
  fi
}

: "${MOON_HOME:?select the pinned nightly}"
: "${FREEBSD_SYSROOT:?point at the ARM64 sysroot containing usr/lib}"
grep -Fqx 'version = "1.0.0-rc3+db98f2bb1-nightly"' "$MOON_HOME/lib/core/moon.mod" || {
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
   compile_package "$pkg"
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
cp _build/pages/{router-en.html,router-zh-CN.html,style.css,bridge.js,transfer.js} \
  apps/dashboard/public/{gateway.webp,icons.svg,mark.webp} "$out/root/www/"
cp _build/wasm-gc/debug/build/openlepus/dashboard/dashboard.wasm "$out/root/www/web.wasm"
