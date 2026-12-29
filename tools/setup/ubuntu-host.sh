#!/usr/bin/env bash
# Print one Ubuntu host package per line. No APT, sudo or runner state required.
set -euo pipefail
source "$(dirname "$0")/versions.sh"
toolchain=("${LLVM_PACKAGES[@]}" cpio)
kernel=(bc bison flex libelf-dev libssl-dev)
media=(device-tree-compiler e2fsprogs gdisk libarchive-tools squashfs-tools u-boot-tools)
board=(libatomic1 libfdt1 libglib2.0-0t64 libslirp0 zlib1g)
guest=(qemu-system-arm libarchive-tools squashfs-tools)
efi=(qemu-efi-aarch64 unzip)
firmware=(bison flex libssl-dev device-tree-compiler)
# Both image stages boot guests. Only the build stage compiles the kernel.
emulation=("${media[@]}" "${efi[@]}" qemu-system-arm tcpdump fdisk mtools)

packages=()
for profile in "${@:?expected at least one Ubuntu host profile}"; do
  case "$profile" in
    toolchain) packages+=("${toolchain[@]}") ;;
    kernel) packages+=("${kernel[@]}") ;;
    board) packages+=("${toolchain[@]}" "${media[@]}" "${board[@]}" gzip) ;;
    board-lab) packages+=(busybox-static libnss3-tools iproute2 qemu-system-arm) ;;
    guest-*)
      packages+=("${toolchain[@]}" "${guest[@]}")
      case "${profile#guest-}" in
        smoke|network|native|services|first-https) packages+=(tcpdump) ;;
        efi) packages+=("${efi[@]}" mtools fdisk) ;;
        rescue) packages+=("${efi[@]}" "${firmware[@]}") ;;
        boot|media|media-*|install) packages+=("${efi[@]}" "${firmware[@]}" fdisk) ;;
        all) packages+=("${efi[@]}" "${firmware[@]}" fdisk mtools tcpdump) ;;
        *) echo "Unknown guest suite: $profile" >&2; exit 2 ;;
      esac ;;
    image-web) packages+=(ca-certificates nodejs npm) ;;
    image-base)
      packages+=("${toolchain[@]}" bash build-essential ca-certificates curl git jq
        make openssl pkg-config python3 xz-utils) ;;
    image-build) packages+=("${emulation[@]}" "${kernel[@]}" "${board[@]}") ;;
    image-browser) packages+=("${emulation[@]}" google-chrome-stable nodejs) ;;
    *) echo "Unknown Ubuntu host profile: $profile" >&2; exit 2 ;;
  esac
done
printf '%s\n' "${packages[@]}" | LC_ALL=C sort -u
