#!/usr/bin/env bash
# Install the pinned SDK from MoonBit's release service into a fresh directory.
set -euo pipefail
destination=$(realpath -m "$1")
[[ ! -e "$destination" ]]
version=1.0.0-rc3%2B59b6157b9
case "$(uname -m)" in
  x86_64) sdk_hash=578dae6dfa7abb5d2a3e7c5072457daeacfeb0ae025623a987a576d43cc10e74 ;;
  aarch64) sdk_hash=239f401389abe4130bae7c5c9f354e2282ec5de938823ffaecc6bd3d9bec4dfc ;;
  *) echo "Unsupported MoonBit SDK architecture" >&2; exit 1 ;;
esac
if [[ -n ${MOONBIT_SETUP_CACHE:-} ]]; then
  archive=${MOONBIT_SETUP_CACHE:?}/archives
  mkdir -p "$archive"
else
  archive=$(mktemp -d)
  trap 'rm -rf -- "$archive"' EXIT
fi
cd "$archive"
fetch() {
  local file=$1 hash=$2 url=$3
  if [[ -f "$file" ]] && printf '%s  %s\n' "$hash" "$file" | sha256sum --check; then
    return
  fi
  curl --retry 3 -fsSL "$url" -o "$file"
  printf '%s  %s\n' "$hash" "$file" | sha256sum --check
}
fetch sdk.tar.gz "$sdk_hash" "https://cli.moonbitlang.com/binaries/$version/moonbit-linux-$(uname -m).tar.gz"
fetch core.tar.gz 29b5deb23d0deee17dfac59f71a68e74df41d5c6fc3a94a8029a50404c88c5e8 "https://cli.moonbitlang.com/cores/core-$version.tar.gz"
mkdir -p "$destination"
tar -xzf sdk.tar.gz -C "$destination"
tar -xzf core.tar.gz -C "$destination/lib"
chmod +x "$destination"/bin/*
export MOON_HOME="$destination" MOON_TOOLCHAIN_ROOT="$destination"
export PATH="$MOON_HOME/bin:$PATH"
moon version --all
if [[ -n ${MOONBIT_SETUP_CACHE:-} ]]; then
  mkdir -p "$MOONBIT_SETUP_CACHE/registry"
  for part in index symbols; do
    if [[ -d "$MOONBIT_SETUP_CACHE/registry/$part" ]]; then
      mkdir -p "$MOON_HOME/registry"
      cp -a "$MOONBIT_SETUP_CACHE/registry/$part" "$MOON_HOME/registry/"
    fi
  done
fi
moon update
if [[ -n ${MOONBIT_SETUP_CACHE:-} && -d "$MOONBIT_SETUP_CACHE/core" ]]; then
  cp -a "$MOONBIT_SETUP_CACHE/core" "$MOON_HOME/lib/core/_build"
else
  moon -C "$MOON_HOME/lib/core" bundle --target native,js,wasm
fi
