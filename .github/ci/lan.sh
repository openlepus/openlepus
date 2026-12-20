#!/usr/bin/env bash
set -euo pipefail
export PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH"
if [[ "$MODE" == quick ]]; then export OPENLEPUS_TEST_MODE=quick; fi
case "$SUITE" in
  smoke)
    OPENLEPUS_SERVICES=native node --test tests/e2e/lan-reboot.test.mjs
    if [[ "$STORAGE" == true ]]; then
      OPENLEPUS_HTTPS_CAPTURE=both node --test --test-name-pattern='settings storage faults' tests/e2e/routing.test.mjs
    fi
    exit 0 ;;
  native|services|all) export OPENLEPUS_SERVICES=native ;;
  *) exit 1 ;;
esac

if [[ "$SUITE" == services || "$SUITE" == all ]]; then
  node --test --test-concurrency=1 tests/e2e/{lease-recovery,reservation-lease,lease-events,activity}.test.mjs
  OPENLEPUS_HTTPS_CAPTURE=both node --test --test-name-pattern='wired guest reservations' tests/e2e/reservation-ui.test.mjs
  moon run tools/build.mbtx -- arm64 observer
  node tests/service-layouts/prepare.mjs --native
  node --test tests/service-layouts/providers.test.mjs
fi

if [[ "$SUITE" == native || "$SUITE" == all ]]; then
  node --test tests/e2e/lan-reboot.test.mjs
  node --test tests/e2e/lan-scope.test.mjs
  node --test tests/e2e/dhcp.test.mjs
  node --test tests/e2e/dhcp-delivery.test.mjs
  node --test tests/e2e/dns-transport.test.mjs
  node --test tests/e2e/dns-leases.test.mjs
  OPENLEPUS_HTTPS_CAPTURE=both node --test --test-name-pattern='WAN DHCP|service readiness|wired device (answers DHCP|leases to)|interrupted network' tests/e2e/routing.test.mjs
fi
