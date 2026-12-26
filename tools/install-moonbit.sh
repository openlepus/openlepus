#!/usr/bin/env bash
# Install the pinned SDK from MoonBit's release service into a fresh directory.
set -euo pipefail
destination=$(realpath -m "$1")
[[ ! -e "$destination" ]]
version=1.0.0-rc3%2Bdb98f2bb1-nightly
case "$(uname -m)" in
  x86_64) sdk_hash=85fb26204e9367d5d4c6d00cabfd928ea9d4e6cf730b12a0d3172573a0275824 ;;
  aarch64) sdk_hash=44451c0c3244ff561f5e3aa9a315aca8e7c3bd9db916f0c3d5383d9d027a8f43 ;;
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
fetch core.tar.gz d1a5dd94ce42df1414fd3839ad9a9852139fc45e42a0057f06898efdce983442 "https://cli.moonbitlang.com/cores/core-$version.tar.gz"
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
  moon -C "$MOON_HOME/lib/core" bundle --target llvm,wasm-gc,wasm
fi
