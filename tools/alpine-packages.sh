#!/usr/bin/env bash
# Prepare only the ARM64 packages consumed by the initramfs file lists.
# Resolve and authenticate downloads using Alpine's package manager.
set -euo pipefail
root=$(realpath "$1")
archives=$(realpath "$2")
shift 2
docker run --rm --user "$(id -u):$(id -g)" \
  --mount "type=bind,source=$root,target=/guest" \
  --mount "type=bind,source=$archives,target=/packages" \
  alpine:3.23 sh -eu -c '
    stage=$(mktemp -d)
    mkdir -p "$stage/etc/apk/keys"
    cp /usr/share/apk/keys/aarch64/*.pub "$stage/etc/apk/keys/"
    apk --root "$stage" --arch aarch64 --no-cache \
      --repository https://dl-cdn.alpinelinux.org/alpine/v3.23/main \
      fetch --output /packages --pkgname-spec "\${name}.apk" "$@"
    for package do
      apk --keys-dir /usr/share/apk/keys/aarch64 extract \
        --no-chown --destination /guest "/packages/$package.apk"
    done
  ' alpine-packages "$@"
