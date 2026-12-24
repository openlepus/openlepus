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
archive=$(mktemp -d)
trap 'rm -rf -- "$archive"' EXIT
cd "$archive"
curl --retry 3 -fsSL "https://cli.moonbitlang.com/binaries/$version/moonbit-linux-$(uname -m).tar.gz" -o sdk.tar.gz
curl --retry 3 -fsSL "https://cli.moonbitlang.com/cores/core-$version.tar.gz" -o core.tar.gz
printf '%s  sdk.tar.gz\n' "$sdk_hash" | sha256sum -c -
printf '%s  core.tar.gz\n' 'd1a5dd94ce42df1414fd3839ad9a9852139fc45e42a0057f06898efdce983442' | sha256sum -c -
mkdir -p "$destination"
tar -xzf sdk.tar.gz -C "$destination"
tar -xzf core.tar.gz -C "$destination/lib"
chmod +x "$destination"/bin/*
export MOON_HOME="$destination" MOON_TOOLCHAIN_ROOT="$destination"
export PATH="$MOON_HOME/bin:$PATH"
moon version --all
moon update
moon -C "$MOON_HOME/lib/core" bundle --target llvm,wasm-gc,wasm
