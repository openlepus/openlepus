#!/usr/bin/env bash
set -euo pipefail
export PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH"
if [[ "$MODE" == quick ]]; then export OPENLEPUS_TEST_MODE=quick; fi
if [[ $SMOKE == true ]]; then
  OPENLEPUS_SERVICES=native moon run tools/e2e.mbtx -- lan-reboot
  if [[ $STORAGE == true ]]; then
    OPENLEPUS_SERVICES=combined OPENLEPUS_HTTPS_CAPTURE=both moon run tools/e2e.mbtx -- storage
  fi
fi

export OPENLEPUS_SERVICES=native
if [[ $SERVICES == true ]]; then
  moon run tools/e2e.mbtx -- leases
  OPENLEPUS_HTTPS_CAPTURE=both moon run tools/e2e.mbtx -- reservations
  moon run tools/build.mbtx -- arm64 observer
  moon run tools/e2e.mbtx -- endurance --filter "resource continuity*"
  moon run tools/e2e.mbtx -- providers
fi

if [[ $NATIVE == true ]]; then
  moon run tools/e2e.mbtx -- lan-reboot
  moon run tools/e2e.mbtx -- lan-scope
  moon run tools/e2e.mbtx -- dhcp
  moon run tools/e2e.mbtx -- dhcp-delivery
  moon run tools/e2e.mbtx -- dns-transport
  moon run tools/e2e.mbtx -- dns-leases
  OPENLEPUS_HTTPS_CAPTURE=both moon run tools/e2e.mbtx -- native-routing
fi
