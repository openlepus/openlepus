#!/usr/bin/env bash
# Prepare only the ARM64 packages consumed by the initramfs file lists.
# Resolve and authenticate downloads using Alpine's package manager.
set -euo pipefail
source "$(dirname "$0")/versions.sh"
root=$(realpath "$1")
archives=$(realpath "$2")
shift 2
read -r -d '' program <<'ALPINE' || true
  root=$1
  archives=$2
  version=$3
  shift 3
  stage=$(mktemp -d)
  trap 'rm -rf -- "$stage"' EXIT
  mkdir -p "$stage/etc/apk/keys"
  cp /usr/share/apk/keys/aarch64/*.pub "$stage/etc/apk/keys/"
  apk --root "$stage" --arch aarch64 --no-cache \
    --repository https://dl-cdn.alpinelinux.org/alpine/v$version/main \
    fetch --output "$archives" --pkgname-spec "\${name}.apk" "$@"
  for package do
    apk --keys-dir /usr/share/apk/keys/aarch64 extract \
      --no-chown --destination "$root" "$archives/$package.apk"
  done
ALPINE
if [[ "${OPENLEPUS_APK_IN_CONTAINER:-}" == 1 ]]; then
  sh -eu -c "$program" alpine-packages "$root" "$archives" "$ALPINE_VERSION" "$@"
else
  docker run --rm --user "$(id -u):$(id -g)" \
    --mount "type=bind,source=$root,target=/guest" \
    --mount "type=bind,source=$archives,target=/packages" \
    "alpine:$ALPINE_VERSION" sh -eu -c "$program" alpine-packages /guest /packages "$ALPINE_VERSION" "$@"
fi
