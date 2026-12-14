#!/usr/bin/env bash
# Build a fresh factory image. Never write an existing device in place.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
case ${1:-} in
  --direct) out=_build/direct; mkdir -p "$out" ;;
  --efi) tools/efi-loader.sh; out=_build/efi ;;
  *) echo "Usage: $0 --direct|--efi" >&2; exit 2 ;;
esac
work=$(mktemp -d "$out/build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
disk=$work/factory.img
if [[ $out == _build/direct ]]; then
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
openssl rand -hex 16 > "$work/device-id"
printf 'sim-radio-v1\n' > "$work/calibration"
grep ' _build/admin/' _build/admin/list > "$work/device.list"
echo "file /etc/device-id $work/device-id 0444 0 0" >> "$work/device.list"
echo "file /etc/calibration $work/calibration 0444 0 0" >> "$work/device.list"
echo "file /etc/update.pub $work/update.pub 0444 0 0" >> "$work/device.list"
_build/kernel/out/usr/gen_init_cpio -t 0 -o "$work/device" "$work/device.list"
(( $(stat -c %s "$work/device") <= 65536 ))
if [[ $out == _build/direct ]]; then
  # Private per-VM provisioning. Never include this directory in a release.
  mkdir -p "$out/provision"
  truncate -s 64K "$work/device"
  openssl rand -hex 8 > "$out/provision/approval"
  cp "$work/device" "$work/update.pub" "$work/settings" "$work/data" "$out/provision/"
  dd if="$disk" of="$out/provision/mbr" bs=512 count=1 status=none
fi
dd if="$work/device" of="$disk" bs=64K seek=1 conv=notrunc status=none
tools/virt-update.sh factory "$@"
tail -c +257 "$out/factory.olst" | dd of="$disk" bs=1M seek=49 conv=notrunc status=none
if [[ $out == _build/efi ]]; then
  # Recovery owns a separate complete copy outside both update targets.
  tail -c +257 "$out/factory.olst" | dd of="$disk" bs=1M seek=145 conv=notrunc status=none
fi
printf 'AOK!' | dd of="$disk" bs=512 seek=8 conv=notrunc status=none
mv "$disk" "$out/factory.img"
