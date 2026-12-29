#!/usr/bin/env bash
set -euo pipefail
moon run tools/image.mbtx -- update test-2 --direct --pad-test
moon run tools/run.mbtx -- probe recovery
export OPENLEPUS_EFI="$OPENLEPUS_RESCUE_FIRMWARE" OPENLEPUS_DIRECT_EFI="$OPENLEPUS_BUILD_DIR/recovery.efi"
export PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH"
OPENLEPUS_RESCUE_DEDICATED=1 moon run tools/e2e.mbtx -- dedicated-rescue
OPENLEPUS_BROWSER_INSTALL=1 OPENLEPUS_UPDATE=1 moon run tools/e2e.mbtx -- firmware
