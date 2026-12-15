#!/usr/bin/env bash
# Make an update from the current build without copying device credentials.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
version=${1:?pass a release identifier}
[[ $version =~ ^[A-Za-z0-9._-]{1,40}$ ]]
case ${2:-} in
  --direct) out=$build_dir/direct ;;
  --efi) out=$build_dir/efi ;;
  *) echo "Usage: $0 VERSION --direct|--efi" >&2; exit 2 ;;
esac
work=$(mktemp -d "$out/sign.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
kernel=$build_dir/kernel/out/arch/arm64/boot/Image
[[ $(head -c 2 "$kernel") == MZ ]] || { echo "Rebuild Linux with CONFIG_EFI=y" >&2; exit 1; }
# Only the factory image includes device.list. Updates carry shared files.
echo "$version" > "$work/version"
cat "$build_dir/pages/initramfs.list" platform/linux/lab.list platform/linux/admin.list - > "$work/list" <<'FILES'
file /etc/release ${WORK_DIR}/version 0444 0 0
file /usr/bin/openssl ${LAB_ROOT}/lab/usr/bin/openssl 0755 0 0
FILES
LAB_ROOT="$build_dir" WORK_DIR="$work" \
  "$build_dir/kernel/out/usr/gen_init_cpio" -t 0 -o "$work/router.cpio" "$work/list"
gzip -n -1 "$work/router.cpio"
archive=$work/router.cpio.gz
truncate -s %512 "$archive"
# Extend the existing zero padding before calculating lengths, hashes and signatures.
if [[ ${3:-} == --pad-test ]]; then
  [[ $2 == --direct && $version == test-2 ]]
  truncate -s +12M "$archive"
elif (( $# != 2 )); then
  exit 2
fi
k=$(stat -c %s "$kernel")
a=$(stat -c %s "$archive")
(( k > 0 && k <= 16777216 && a > 0 && a <= 32505856 && a % 512 == 0 ))
le32() {
  local i
  for i in 0 8 16 24; do printf '%b' "$(printf '\\%03o' "$(( ($1 >> i) & 255 ))")"; done
}
{
  printf OLST
  le32 "$k"
  le32 "$a"
  printf virt-a64
} > "$work/header"
if [[ $2 == --direct ]]; then
  printf OLIM >> "$work/header"
  truncate -s 32 "$work/header"
  openssl dgst -sha256 -binary "$kernel" >> "$work/header"
  openssl dgst -sha256 -binary "$archive" >> "$work/header"
  printf %s "$version" >> "$work/header"
fi
truncate -s 512 "$work/header"
cat "$work/header" "$kernel" > "$work/system"
truncate -s %512 "$work/system"
cat "$archive" >> "$work/system"
openssl dgst -sha256 -sign "$out/signing.pem" -out "$work/sig" "$work/system"
[[ $(stat -c %s "$work/sig") == 256 ]]
cat "$work/sig" "$work/system" > "$work/package"
mv "$work/package" "$out/$version.olst"
if [[ $2 == --direct ]]; then
  # Sign only the bounded manifest. The existing bootable slot is unchanged.
  python3 - "$work/system" "$work/manifest" <<'PY'
import hashlib
from pathlib import Path
import sys

slot, manifest = map(Path, sys.argv[1:])
with slot.open("rb") as src, manifest.open("wb") as dst:
    header = src.read(512)
    if len(header) != 512 or header[:4] != b"OLST" or header[20:24] != b"OLIM":
        raise ValueError("invalid direct slot")
    dst.write(b"OLUP" + header[4:])
    src.seek(0)
    while block := src.read(128 * 1024):
        dst.write(hashlib.sha256(block).digest())
PY
  openssl dgst -sha256 -sign "$out/signing.pem" -out "$work/sig" "$work/manifest"
  [[ $(stat -c %s "$work/sig") == 256 ]]
  cat "$work/sig" "$work/manifest" "$work/system" > "$work/stream"
  (( $(stat -c %s "$work/stream") <= 48 * 1024 * 1024 ))
  mv "$work/stream" "$out/$version.olup"
fi
