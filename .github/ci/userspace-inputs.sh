#!/usr/bin/env bash
# Run immediately after checkout. Fingerprint tracked modes, paths and blobs.
# Include the whole workspace graph on both sides, including newly added modules.
set -euo pipefail
common=(moon.work ':(glob)**/moon.mod' ':(glob)**/moon.mod.json'
        tools/arm64/driver.mbtx tools/setup/install-moonbit.sh
        tools/setup/versions.sh tools/setup/ubuntu-packages.sh .github/actions/setup-moonbit .github/ci/userspace-inputs.sh)
digest() {
  {
    git ls-files --stage -z -- "${common[@]}"
    git ls-files --stage -z -- "$@"
  } | sha256sum | cut -d' ' -f1
}

# Dashboard is JS-only. Rescue firmware is outside the Linux workspace.
# A manifest edit still invalidates both keys.
native=$(digest apps libs services \
  ':!apps/dashboard' ':!apps/rescue' ':!apps/manager/build_pages' ':!apps/manager/build_plug' ':!apps/manager/rescue_pages')
web=$(digest tools/setup/install-web.sh .github/actions/setup-web tests/e2e/package-lock.json apps/manager/internal/scripts apps/dashboard apps/manager/build_pages apps/manager/internal/artifacts \
  libs assets platform/linux/initramfs.list ':!apps/dashboard/plug')
echo "native=arm64-$native"
echo "web=web-$web"
