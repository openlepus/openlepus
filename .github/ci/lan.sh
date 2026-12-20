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
  services) profiles=(combined split) ;;
  reference-dhcp) profiles=(dhcp) ;;
  reference-dns) profiles=(dns) ;;
  native) profiles=(native) ;;
  all) profiles=(combined native split dhcp dns) ;;
  *) exit 1 ;;
esac
for profile in "${profiles[@]}"; do
  export OPENLEPUS_SERVICES=$profile
  echo "::group::LAN services with $profile"
  if [[ "$profile" == native ]]; then
    node --test tests/e2e/lan-reboot.test.mjs
    node --test tests/e2e/lan-scope.test.mjs
  fi
  node --test tests/e2e/dhcp.test.mjs
  node --test --test-concurrency=1 tests/e2e/{lease-recovery,reservation-lease,lease-events}.test.mjs
  if [[ "$profile" == combined ]]; then
    node --test tests/e2e/activity.test.mjs
    echo "::endgroup::"
    continue
  fi
  if [[ "$profile" == dhcp || "$profile" == native ]]; then
    node --test tests/e2e/dhcp-delivery.test.mjs
    OPENLEPUS_HTTPS_CAPTURE=both node --test --test-name-pattern='wired guest reservations' tests/e2e/reservation-ui.test.mjs
  fi
  if [[ "$profile" != dhcp ]]; then node --test tests/e2e/dns-transport.test.mjs; fi
  if [[ "$profile" == dns || "$profile" == native ]]; then node --test tests/e2e/dns-leases.test.mjs; fi
  case "$profile" in
    split|dhcp) cases='WAN DHCP|interrupted network|service readiness|wired device' ;;
    dns|native)
      cases='WAN DHCP|service readiness|wired device (answers DHCP|leases to)'
      if [[ "$profile" == native ]]; then cases+='|interrupted network'; fi ;;
  esac
  OPENLEPUS_HTTPS_CAPTURE=both node --test --test-name-pattern="$cases" tests/e2e/routing.test.mjs
  echo "::endgroup::"
done
