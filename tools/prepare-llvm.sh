#!/usr/bin/env bash
# Bundle a private host core without modifying the selected MoonBit installation.
set -euo pipefail
sdk=$(realpath "${MOON_HOME:?select the pinned SDK}")
out=${1:?supply a new absolute directory for MOON_TOOLCHAIN_ROOT}
[[ $out == /* && ! -e $out ]]
grep -Fxq 'version = "1.0.0-rc3+db98f2bb1-nightly"' "$sdk/lib/core/moon.mod"
raw=async/raw_fd/moon.pkg
grep -Fxq 'supported_targets = "-all+native"' "$sdk/lib/core/$raw"
mkdir "$out"
mkdir "$out/lib" "$out/lib/core"
ln -s "$sdk/bin" "$sdk/include" "$sdk/share" "$out/"
for path in "$sdk"/lib/*; do
  [[ $path == "$sdk/lib/core" ]] || ln -s "$path" "$out/lib/"
done
# Exclude build products and the SDK repository metadata.
for path in "$sdk"/lib/core/*; do
  [[ $path == "$sdk/lib/core/_build" ]] || cp -RL "$path" "$out/lib/core/"
done
sed -i 's/^supported_targets = "-all+native"$/supported_targets = "-all+native+llvm"/' "$out/lib/core/$raw"
if [[ -n ${MOONBIT_SETUP_CACHE:-} && -d "$MOONBIT_SETUP_CACHE/llvm" ]]; then
  cp -a "$MOONBIT_SETUP_CACHE/llvm" "$out/lib/core/_build"
else
  MOON_TOOLCHAIN_ROOT="$out" moon -C "$out/lib/core" bundle --target llvm,wasm-gc,wasm
fi
