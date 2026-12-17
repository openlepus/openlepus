#!/usr/bin/env bash
# Sign the public roots in a disposable directory. Never include the observer
# or device identity, and never use a release key or write to a slot directory.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
build_dir=$(moon run tools/build.mbtx -- root)
out=$(mktemp -d "$build_dir/.layout-sign.XXXXXXXX")
trap 'rm -rf -- "$out"' EXIT
openssl genrsa -out "$out/signing.pem" 2048 2>/dev/null
openssl pkey -in "$out/signing.pem" -pubout -out "$out/pub.pem"
kernel=$build_dir/kernel/out/arch/arm64/boot/Image
for layout in separate family single separate-init family-init single-init; do
  root=$build_dir/layouts/$layout/root.cpio
  work=$out/$layout
  mkdir "$work"
  gzip -n -1 -c "$root" > "$work/archive"
  truncate -s %512 "$work/archive"
  moon run tools/image.mbtx -- sign "$kernel" "$work/archive" layout "$out" "$work" --direct
  openssl dgst -sha256 -verify "$out/pub.pem" -signature "$work/sig" "$work/manifest" >/dev/null
  printf '%s root=%s signed-slot=%s signed-stream=%s\n' "$layout" \
    "$(stat -c %s "$root")" "$(stat -c %s "$out/layout.olst")" "$(stat -c %s "$out/layout.olup")"
done
