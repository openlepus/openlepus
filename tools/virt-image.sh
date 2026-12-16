#!/usr/bin/env bash
# Build a fresh factory image. Never write an existing device in place.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
. tools/lib/device-identity.sh
. tools/lib/publish.sh
case ${1:-} in
  --direct) model=U-Boot; out=$build_dir/direct; mkdir -p "$out" ;;
  --efi) model=EFI; moon run tools/efi.mbtx -- loader; out=$build_dir/efi ;;
  *) echo "Usage: $0 --direct|--efi" >&2; exit 2 ;;
esac
work=$(mktemp -d "$out/build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
disk=$work/factory.img
if [[ $1 == --direct ]]; then
  truncate -s 145M "$disk"
  sfdisk --quiet "$disk" <<'MBR'
label: dos
start=2048, size=32768, type=83
start=34816, size=65536, type=83
start=100352, size=196608, type=83
MBR
  mkfs.ext4 -q -F -L openlepus-data "$work/data" 16M
  dd if="$work/data" of="$disk" bs=1M seek=1 conv=notrunc status=none
  printf OLRCvirt-a64 | dd of="$disk" bs=512 seek=10 conv=notrunc status=none
else
  truncate -s 193M "$disk"
  sfdisk --quiet "$disk" <<'MBR'
label: dos
start=2048, size=32768, type=ef, bootable
start=34816, size=65536, type=83
start=100352, size=294912, type=83
MBR
  esp=$work/esp
  truncate -s 16M "$esp"
  mformat -i "$esp" ::
  mmd -i "$esp" ::EFI ::EFI/BOOT
  mcopy -i "$esp" "$out/BOOTAA64.EFI" ::EFI/BOOT/
  dd if="$esp" of="$disk" bs=1M seek=1 conv=notrunc status=none
fi
mkfs.ext4 -q -F "$work/settings" 32M
dd if="$work/settings" of="$disk" bs=1M seek=17 conv=notrunc status=none
if [[ ! -f $out/signing.pem ]]; then
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$work/key" 2>/dev/null
  mv "$work/key" "$out/signing.pem"
fi
openssl pkey -in "$out/signing.pem" -pubout -out "$work/update.pub"
provision_device "$work/admin" "$model"
printf 'sim-radio-v1\n' > "$work/calibration"
cat platform/linux/device.list - > "$work/device.list" <<'FILES'
file /etc/device-id ${WORK_DIR}/admin/device-id 0444 0 0
file /etc/calibration ${WORK_DIR}/calibration 0444 0 0
file /etc/update.pub ${WORK_DIR}/update.pub 0444 0 0
FILES
LAB_ROOT="$work" WORK_DIR="$work" \
  "$build_dir/kernel/out/usr/gen_init_cpio" -t 0 -o "$work/device" "$work/device.list"
(( $(stat -c %s "$work/device") <= 65536 ))
outputs=(admin factory.img)
if [[ $1 == --direct ]]; then
  # Private per-VM provisioning. Never include this directory in a release.
  outputs+=(provision)
  mkdir "$work/provision"
  truncate -s 64K "$work/device"
  openssl rand -hex 8 > "$work/provision/approval"
  cp "$work/device" "$work/update.pub" "$work/settings" "$work/data" "$work/provision/"
  dd if="$disk" of="$work/provision/mbr" bs=512 count=1 status=none
fi
dd if="$work/device" of="$disk" bs=64K seek=1 conv=notrunc status=none
tools/virt-update.sh factory "$@"
tail -c +257 "$out/factory.olst" | dd of="$disk" bs=1M seek=49 conv=notrunc status=none
if [[ $1 == --efi ]]; then
  # Recovery owns a separate complete copy outside both update targets.
  tail -c +257 "$out/factory.olst" | dd of="$disk" bs=1M seek=145 conv=notrunc status=none
fi
printf 'AOK!' | dd of="$disk" bs=512 seek=8 conv=notrunc status=none
publish_outputs "$work" "$out" "${outputs[@]}"
