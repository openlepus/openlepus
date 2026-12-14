#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=_build/efi
mkdir -p "$out"
if [[ ! -f $out/headers.deb ]]; then
  curl -fsSL --retry 3 https://deb.debian.org/debian/pool/main/g/gnu-efi/gnu-efi_3.0.18-1+deb13u1_arm64.deb -o "$out/headers.deb.part"
  mv "$out/headers.deb.part" "$out/headers.deb"
fi
echo "0934f575d002553f2c241829c5b0bf3fcbdfa27a606c72ccd87870e705ff8ad1  $out/headers.deb" | sha256sum -c -
ar p "$out/headers.deb" data.tar.xz | tar -xJf - -C "$out" ./usr/include
