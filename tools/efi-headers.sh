#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
out=$build_dir/efi
mkdir -p "$out"
tools/lib/download.sh "$out/headers.deb" \
  0934f575d002553f2c241829c5b0bf3fcbdfa27a606c72ccd87870e705ff8ad1 \
  https://deb.debian.org/debian/pool/main/g/gnu-efi/gnu-efi_3.0.18-1+deb13u1_arm64.deb
ar p "$out/headers.deb" data.tar.xz | tar -xJf - -C "$out" ./usr/include
