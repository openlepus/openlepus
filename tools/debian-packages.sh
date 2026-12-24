#!/usr/bin/env bash
# Acquire distribution packages through apt in an isolated Debian user space.
set -euo pipefail
profile=$1
destination=$(realpath -m "$2")
shift 2
mkdir -p "$destination"
read -r -d '' program <<'DEBIAN' || true
  profile=$1
  shift
  if [ "$profile" != qemu ]; then
    dpkg --add-architecture arm64
  fi
  apt-get -o Acquire::Retries=3 update -qq >&2
  stage=$(mktemp -d)
  chown _apt "$stage"
  cd "$stage"
  mkdir root
  case "$profile" in
    qemu)
      apt-get -o Acquire::Retries=3 download "$@" >&2
      for package in ./*.deb; do dpkg-deb --extract "$package" root; done
      tar -C root -cf - usr
      ;;
    efi)
      apt-get -o Acquire::Retries=3 download gnu-efi:arm64 >&2
      dpkg-deb --extract ./gnu-efi_*.deb root
      tar -C root -cf - usr/include usr/share/doc/gnu-efi/copyright
      ;;
    sysroot)
      apt-get -o Acquire::Retries=3 download musl-dev:arm64 linux-libc-dev-arm64-cross libclang-rt-18-dev:arm64 >&2
      dpkg-deb --extract ./musl-dev_*.deb root
      dpkg-deb --extract ./linux-libc-dev-arm64-cross_*.deb root
      dpkg-deb --extract ./libclang-rt-18-dev_*.deb runtime
      cp runtime/usr/lib/llvm-18/lib/clang/18/lib/linux/libclang_rt.builtins-aarch64.a root/
      tar -C root -cf - .
      ;;
    *) exit 2 ;;
  esac
DEBIAN
if [[ "${OPENLEPUS_APT_IN_CONTAINER:-}" == 1 ]]; then
  sh -eu -c "$program" debian-packages "$profile" "$@"
else
  docker run --rm debian:13-slim sh -eu -c "$program" debian-packages "$profile" "$@"
fi | tar --no-same-owner -xf - -C "$destination"
