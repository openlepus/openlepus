#!/usr/bin/env bash
set -euo pipefail
qemu_path="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH"
PATH="$qemu_path" moon run tools/e2e.mbtx -- netlink-mutation
case "$MODE" in
  compare) flags=(--compare) ;;
  full) flags=() ;;
  quick) flags=(--quick) ;;
  *) exit 2 ;;
esac
OPENLEPUS_SERVICES=combined OPENLEPUS_HTTPS_CAPTURE=both moon run tools/run.mbtx -- test "${flags[@]}"
PATH="$qemu_path" moon run tools/e2e.mbtx -- dhcpclient
