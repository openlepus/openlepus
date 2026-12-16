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
cat "$build_dir/pages/initramfs.list" platform/linux/{network,lab,admin,radio}.list - > "$work/list" <<'FILES'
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
. tools/lib/sign-update.sh
sign_update "$kernel" "$archive" "$version" "$out" "$work" "$2"
