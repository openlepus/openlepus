#!/usr/bin/env bash
set -euo pipefail
qemu_path="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH"
e2e() {
  PATH="$qemu_path" moon run tools/e2e.mbtx -- "$@"
}

case "$SUITE" in
  smoke|native|all) e2e service-restart ;;
esac
case "$SUITE" in
  first-https|native|all)
    OPENLEPUS_HTTPS_BOOTS="${HTTPS_BOOTS:-2}" OPENLEPUS_HTTPS_CAPTURE=both e2e wired-https ;;
esac

if [[ $SUITE == network || $SUITE == all ]]; then
  e2e netlink-mutation
  case "$MODE" in
    compare) flags=(--compare) ;;
    full) flags=() ;;
    quick) flags=(--quick) ;;
    *) exit 2 ;;
  esac
  OPENLEPUS_HTTPS_CAPTURE=both moon run tools/run.mbtx -- test "${flags[@]}"
  e2e dhcpclient
fi

if [[ $SUITE == native || $SUITE == all ]]; then
  moon run tools/build.mbtx -- arm64 ntp
  moon run tools/run.mbtx -- ntp
  if [[ ${COMPATIBILITY:-false} == true ]]; then
    PATH="$qemu_path" moon -C tests/compatibility test clients --deny-warn
  fi
fi

case "$SUITE" in
  smoke|native|services|all) bash .github/ci/lan.sh ;;
esac
if [[ $SUITE == services || $SUITE == all ]]; then
  moon run tools/run.mbtx -- probe linux
fi
