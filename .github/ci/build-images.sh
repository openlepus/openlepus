#!/usr/bin/env bash
set -euo pipefail
source tools/setup/versions.sh

# Keep the cache fingerprint and the public build context in sync.
inputs=(.github/ci/{Dockerfile,Dockerfile.dockerignore,build-images.sh,install-image-packages.sh}
        tools/setup/{versions,install-moonbit,install-web,ubuntu-host,ubuntu-packages,alpine-packages}.sh
        platform/linux/{device,lab}.packages tests/e2e/{package,package-lock}.json)
if [[ ${1:-} == key ]]; then
  digest=$(sha256sum "${inputs[@]}" | sha256sum)
  # Refresh moving Ubuntu, Alpine and Chrome inputs even without a recipe change.
  echo "ci-images-v1-$RUNNER_ARCH-$(date -u +%G-W%V)-${digest%% *}"
  exit 0
fi

context=$(mktemp -d)
trap 'rm -rf -- "$context"' EXIT
cp --parents "${inputs[@]}" "$context"
build_image() {
  local target=$1
  shift
  docker build --build-context "ubuntu=docker-image://ubuntu:$UBUNTU_VERSION" \
    --build-context "alpine=docker-image://alpine:$ALPINE_VERSION" \
    --build-arg "LLVM_BIN=$LLVM_BIN" --file "$context/.github/ci/Dockerfile" \
    --target "$target" --tag "openlepus-ci:$target" "$@" "$context"
}

case "${1:-build}" in
  build) build_image build; build_image browser ;;
  check) build_image build --check; build_image browser --check ;;
  *) echo "Usage: $0 [build|check|key]" >&2; exit 2 ;;
esac
