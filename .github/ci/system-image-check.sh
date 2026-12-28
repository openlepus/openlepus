#!/usr/bin/env bash
set -euo pipefail
# The cached SDK layer can predate dependencies in this checkout.
moon update
export OPENLEPUS_BUILD_DIR=.local/ci-system-image
export OPENLEPUS_RESCUE_FIRMWARE=/usr/share/AAVMF/AAVMF_CODE.fd
export OPENLEPUS_TEST_MODE=quick
export JOBS=$(nproc)
test -s "$OPENLEPUS_RESCUE_FIRMWARE"
moon run tools/build.mbtx -- qemu
export PATH="$PWD/$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH"
qemu-system-aarch64 --version
npm ci --prefix tests/e2e --ignore-scripts --no-audit --no-fund
export PATH="$PWD/tests/e2e/node_modules/.bin:$PATH"

moon run tools/build.mbtx -- kernel
moon run tools/build.mbtx -- arm64 guest
moon run tools/image.mbtx -- lab
moon run tools/image.mbtx -- device
moon run tools/e2e.mbtx -- audit-image "$OPENLEPUS_BUILD_DIR/device/boot.cpio"
moon -C tests/e2e/host test lan/embedded_lan_test.mbt --deny-warn

moon run tools/firmware.mbtx -- rescue --efi-only
moon -C tests/e2e/host test rescue/rescue_test.mbt --filter 'standalone EFI Rescue with blank' --deny-warn

moon run tools/build.mbtx -- qemu bpi-r3
moon run tools/build.mbtx -- kernel bpi-r3
moon run tools/image.mbtx -- bpi-r3
moon run tools/e2e.mbtx -- board
