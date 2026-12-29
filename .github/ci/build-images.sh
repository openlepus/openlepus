#!/usr/bin/env bash
set -euo pipefail

# Keep the cache fingerprint and the public build context in sync.
inputs=(.github/ci/{Dockerfile,Dockerfile.dockerignore,build-images.sh}
        tools/{install-moonbit,ubuntu-packages,alpine-packages}.sh
        platform/linux/lab.packages tests/e2e/{package,package-lock}.json)
if [[ ${1:-} == key ]]; then
  digest=$(sha256sum "${inputs[@]}" | sha256sum)
  # Refresh moving Ubuntu, Alpine and Chrome inputs even without a recipe change.
  echo "ci-images-v1-$RUNNER_ARCH-$(date -u +%G-W%V)-${digest%% *}"
  exit 0
fi

context=$(mktemp -d)
trap 'rm -rf -- "$context"' EXIT
cp --parents "${inputs[@]}" "$context"
for target in build browser; do
  docker build --file "$context/.github/ci/Dockerfile" --target "$target" \
    --tag "openlepus-ci:$target" "$context"
done
