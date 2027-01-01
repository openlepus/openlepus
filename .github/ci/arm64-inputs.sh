#!/usr/bin/env bash
set -euo pipefail
source tools/setup/versions.sh
packages=()
if [[ "$PROFILE" == alpine || "$PROFILE" == reference || "$PROFILE" == device ]]; then
  mapfile -t packages < platform/linux/device.packages
  if [[ "$PROFILE" != device ]]; then
    mapfile -t -O "${#packages[@]}" packages < platform/linux/lab.packages
  fi
  if [[ "$PROFILE" == reference ]]; then
    mapfile -t -O "${#packages[@]}" packages < platform/linux/reference.packages
  fi
fi
if [[ "$HIT" != true ]] || ! (cd "$STORE" && sha256sum --check --status SHA256SUMS); then
  if [[ -e "$STORE" ]]; then mv "$STORE" "$(mktemp -d)/incomplete"; fi
  if (( ${#packages[@]} )); then
    mkdir -p "$STORE/files/"{root,apk}
    # Avoid pulling the image for every target. Retry transport failures
    # before invoking the unchanged, signature-checking package recipe.
    image="alpine:$ALPINE_VERSION"
    if ! docker image inspect "$image" >/dev/null 2>&1; then
      docker pull "$image" || docker pull "$image"
    fi
    bash tools/setup/alpine-packages.sh "$STORE/files/root" "$STORE/files/apk" "${packages[@]}"
  else
    bash tools/setup/ubuntu-packages.sh "$PROFILE" "$STORE/files"
  fi
  (cd "$STORE" && find files -type f -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
  HIT=false
fi
case "$PROFILE" in
  alpine|reference|device)
    for package in "${packages[@]}"; do
      test -s "$STORE/files/apk/$package.apk"
    done
    test -x "$STORE/files/root/lib/ld-musl-aarch64.so.1"
    if [[ "$PROFILE" != device ]]; then
      test -x "$STORE/files/root/sbin/ip"
      test -s "$STORE/files/root/usr/lib/libmnl.so.0"
    fi
    echo "OPENLEPUS_ALPINE_STORE=$STORE/files" >> "$GITHUB_ENV" ;;
  sysroot)
    test -s "$STORE/files/libclang_rt.builtins-aarch64.a"
    test -s "$STORE/files/usr/lib/aarch64-linux-musl/libc.a"
    echo "OPENLEPUS_ARM64_SYSROOT=$STORE/files" >> "$GITHUB_ENV" ;;
  efi)
    test -s "$STORE/files/usr/include/efi/efi.h"
    echo "OPENLEPUS_EFI_HEADERS=$STORE/files" >> "$GITHUB_ENV" ;;
  *) exit 2 ;;
esac
echo "ARM64 $PROFILE cache hit: $HIT" >> "$GITHUB_STEP_SUMMARY"
