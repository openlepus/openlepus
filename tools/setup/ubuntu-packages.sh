#!/usr/bin/env bash
# Acquire ARM64 build inputs through apt in an isolated Ubuntu user space.
set -euo pipefail
source "$(dirname "$0")/versions.sh"
profile=$1
destination=$(realpath -m "$2")
mkdir -p "$destination"
# Local firmware profiles share one download. CI requests a fresh efi tree.
if [[ $profile == efi-cached ]]; then
  exec 9>"$destination/.gnu-efi-lock"
  flock 9
  marker="$destination/.gnu-efi-from-ubuntu-$UBUNTU_VERSION-apt"
  if [[ -e "$marker" ]]; then exit 0; fi
  profile=efi
fi
read -r -d '' program <<'UBUNTU' || true
  profile=$1
  llvm=$2
  runtime_package=libclang-rt-${llvm}-dev
  . /etc/os-release
  dpkg --add-architecture arm64
  sed -i '/^Architectures:/d; /^Types:/a Architectures: amd64' /etc/apt/sources.list.d/ubuntu.sources
  cat > /etc/apt/sources.list.d/arm64.sources <<SOURCES
Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports
Suites: $VERSION_CODENAME $VERSION_CODENAME-updates $VERSION_CODENAME-security
Components: main universe
Architectures: arm64
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
SOURCES
  apt-get -o Acquire::Retries=3 update -qq >&2
  stage=$(mktemp -d)
  chown _apt "$stage"
  cd "$stage"
  mkdir root
  case "$profile" in
    efi)
      apt-get -o Acquire::Retries=3 download gnu-efi:arm64 >&2
      dpkg-deb --extract ./gnu-efi_*.deb root
      tar -C root -cf - usr/include usr/share/doc/gnu-efi/copyright
      ;;
    sysroot)
      apt-get -o Acquire::Retries=3 download musl-dev:arm64 linux-libc-dev-arm64-cross "$runtime_package:arm64" >&2
      dpkg-deb --extract ./musl-dev_*.deb root
      dpkg-deb --extract ./linux-libc-dev-arm64-cross_*.deb root
      dpkg-deb --extract ./"${runtime_package}"_*.deb runtime
      cp runtime/usr/lib/llvm-$llvm/lib/clang/$llvm/lib/linux/libclang_rt.builtins-aarch64.a root/
      tar -C root -cf - .
      ;;
    *) exit 2 ;;
  esac
UBUNTU
if [[ "${OPENLEPUS_APT_IN_CONTAINER:-}" == 1 ]]; then
  sh -eu -c "$program" ubuntu-packages "$profile" "$LLVM_MAJOR"
else
  docker run --rm "ubuntu:$UBUNTU_VERSION" sh -eu -c "$program" ubuntu-packages "$profile" "$LLVM_MAJOR"
fi | tar --no-same-owner -xf - -C "$destination"
if [[ $1 == efi-cached ]]; then touch "$marker"; fi
