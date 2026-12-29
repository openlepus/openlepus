#!/usr/bin/env bash
set -euo pipefail
bash .github/ci/installed.sh --direct
moon run tools/image.mbtx -- factory --direct --lab-reference
moon run tools/image.mbtx -- update test-2 --direct --lab-reference
export OPENLEPUS_EFI="$OPENLEPUS_RESCUE_FIRMWARE" OPENLEPUS_DIRECT_EFI="$OPENLEPUS_BUILD_DIR/direct.efi"
export PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH"
OPENLEPUS_LAB_REFERENCE=1 OPENLEPUS_UPDATE=1 OPENLEPUS_RECOVERY=1 moon run tools/e2e.mbtx -- lab-reference
