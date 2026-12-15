#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh

port=${1-8787}
ram=${2-512}
if (( $# > 2 )) || [[ ! $port =~ ^0*[0-9]{1,5}$ || ! $ram =~ ^0*[0-9]{1,4}$ ]] ||
   (( 10#$port < 1024 || 10#$port > 65535 || 10#$ram < 128 || 10#$ram > 4096 )); then
  echo "Usage: tools/virt.sh [port (1024-65535) [RAM in MiB (128-4096)]]" >&2
  exit 2
fi
port=$((10#$port))
ram=$((10#$ram))
kernel=$build_dir/kernel/out/arch/arm64/boot/Image
archive=$build_dir/kernel/initramfs.cpio
if [[ ! -f $kernel || ! -f $archive ]]; then
  echo "Build the kernel and guest archive first (see docs/testing.md)" >&2
  exit 1
fi

# Keep Host and Origin identical on both sides of the loopback forward.
forward="tcp:127.0.0.1:$port-10.0.2.15:$port"
cmdline="console=ttyAMA0 rdinit=/init ip=10.0.2.15:::255.255.255.0::eth0:off OPENLEPUS_PORT=$port"
echo "Host dashboard  http://127.0.0.1:$port/"
echo "Serial console  status  restart  reboot  poweroff"
exec qemu-system-aarch64 -machine virt,accel=tcg -cpu cortex-a57 -m "${ram}M" \
  -nodefaults -no-user-config -display none -monitor none -serial stdio \
  -netdev "user,id=lan,restrict=on,hostfwd=$forward" \
  -device virtio-net-device,netdev=lan -device virtio-rng-device \
  -kernel "$kernel" -initrd "$archive" -append "$cmdline"
