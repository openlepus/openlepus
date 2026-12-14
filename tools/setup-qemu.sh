#!/usr/bin/env bash
# Install a private ARM64 system emulator without changing the system packages.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -sm) == "Linux x86_64" ]] || { echo "Expected Linux x86_64" >&2; exit 1; }
root="$PWD/_build/qemu"
mkdir -p "$root/debs" "$root/bin"
mirror=${DEBIAN_MIRROR:-https://deb.debian.org/debian}
while read -r hash path; do
  file="$root/debs/${path##*/}"
  if [[ ! -f $file ]]; then
    curl -fsSL --retry 3 "$mirror/$path" -o "$file.part"
    echo "$hash  $file.part" | sha256sum -c -
    mv "$file.part" "$file"
  fi
  echo "$hash  $file" | sha256sum -c -
  ar p "$file" data.tar.xz | tar -xJf - -C "$root" ./usr
done < tools/qemu.sha256
cat > "$root/bin/qemu-system-aarch64" <<'WRAPPER'
#!/bin/sh
root=$(dirname "$0")/../usr
export LD_LIBRARY_PATH="$root/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$root/bin/qemu-system-aarch64" "$@"
WRAPPER
chmod +x "$root/bin/qemu-system-aarch64"
version=$("$root/bin/qemu-system-aarch64" --version)
echo "$version"
[[ $version == "QEMU emulator version 10.0.13 "* ]]
