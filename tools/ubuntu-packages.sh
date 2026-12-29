#!/usr/bin/env bash
# Acquire ARM64 build inputs through apt in an isolated Ubuntu user space.
set -euo pipefail
profile=$1
destination=$(realpath -m "$2")
shift 2
mkdir -p "$destination"
read -r -d '' program <<'UBUNTU' || true
  profile=$1
  if [ "$profile" = sysroot ]; then cat > /tmp/llvm.sources; fi
  shift
  dpkg --add-architecture arm64
  sed -i '/^Architectures:/d; /^Types:/a Architectures: amd64' /etc/apt/sources.list.d/ubuntu.sources
  cat > /etc/apt/sources.list.d/arm64.sources <<'SOURCES'
Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports
Suites: resolute resolute-updates resolute-security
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
      apt-get -o Acquire::Retries=3 install -y --no-install-recommends ca-certificates >&2
      mv /tmp/llvm.sources /etc/apt/sources.list.d/llvm.sources
      apt-get -o Acquire::Retries=3 update -qq >&2
      apt-get -o Acquire::Retries=3 download musl-dev:arm64 linux-libc-dev-arm64-cross libclang-rt-23-dev:arm64 >&2
      dpkg-deb --extract ./musl-dev_*.deb root
      dpkg-deb --extract ./linux-libc-dev-arm64-cross_*.deb root
      dpkg-deb --extract ./libclang-rt-23-dev_*.deb runtime
      cp runtime/usr/lib/llvm-23/lib/clang/23/lib/linux/libclang_rt.builtins-aarch64.a root/
      tar -C root -cf - .
      ;;
    *) exit 2 ;;
  esac
UBUNTU
source_dir=$(dirname "$0")
if [[ "${OPENLEPUS_APT_IN_CONTAINER:-}" == 1 ]]; then
  sh -eu -c "$program" ubuntu-packages "$profile" "$@"
else
  docker run --rm -i ubuntu:26.04 sh -eu -c "$program" ubuntu-packages "$profile" "$@"
fi < "$source_dir/apt/llvm.sources" | tar --no-same-owner -xf - -C "$destination"
