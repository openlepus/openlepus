#!/usr/bin/env bash
# Limit the host checks to the declared build tools and system utilities.
set -euo pipefail
bin=$(mktemp -d)
trap 'rm -rf -- "$bin"' EXIT
for cmd in moon moonc moonrun moonfmt mooninfo cc gcc clang llvm-ar ar ld ld.lld lld \
  as nm strip objcopy readelf ranlib env which bash sh setsid kill ln chmod mkdir \
  cp rm stat truncate cpio openssl curl sha256sum cut cat grep sed awk sort uniq \
  tar gzip xz uname dirname basename realpath readlink find head tail sleep printf \
  mktemp tr wc diff dd tee touch mv pwd date test id getconf file du cmp install jq; do
  path=$(type -P "$cmd") || continue
  ln -s "$path" "$bin/$cmd"
done
export PATH="$bin"
if command -v node || command -v npm; then
  echo 'Unexpected Node.js installation on the host test PATH' >&2
  exit 1
fi
moon run tools/e2e.mbtx -- host-tools
moon run tools/e2e.mbtx -- guest-plan
moon -C tests/e2e/host test firmware/uart_test.mbt lab/forwarding_wbtest.mbt network bpi_r3/serial_test.mbt bpi_r3/trace --deny-warn
