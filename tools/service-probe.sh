#!/usr/bin/env bash
# Run the same client against an isolated Linux worker or embedded Web Rescue.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
unset OPENLEPUS_UBOOT OPENLEPUS_EFI OPENLEPUS_SERVICES OPENLEPUS_RESCUE_DHCP OPENLEPUS_RESCUE_DNS
export OPENLEPUS_PROBE_TARGET=${1:-}
case "$OPENLEPUS_PROBE_TARGET" in
  linux|rescue) args=() ;;
  direct|recovery) args=("--$1") ;;
  *) echo "Usage: $0 linux|rescue|direct|recovery" >&2; exit 2 ;;
esac
if [[ $1 != linux ]]; then
  for metrics in 0 1; do
    for probe in 0 1; do
      OPENLEPUS_RESCUE_METRICS=$metrics OPENLEPUS_RESCUE_PROBE=$probe \
        tools/rescue.sh "${args[@]}"
    done
  done
fi
PATH="$build_dir/qemu/bin:$PATH" node --test tests/e2e/service-probe.test.mjs
if [[ $1 == rescue ]]; then
  for metrics in 0 1; do
    OPENLEPUS_RESCUE_METRICS=$metrics OPENLEPUS_RESCUE_PROBE=0 \
      OPENLEPUS_RESCUE_DHCP=1 tools/rescue.sh
  done
  PATH="$build_dir/qemu/bin:$PATH" node --test tests/e2e/rescue-dhcp.test.mjs
  OPENLEPUS_SERVICES=dhcp PATH="$build_dir/qemu/bin:$PATH" \
    node --test tests/e2e/rescue-lease-recovery.test.mjs
  for metrics in 0 1; do
    OPENLEPUS_RESCUE_METRICS=$metrics OPENLEPUS_RESCUE_PROBE=0 \
      OPENLEPUS_RESCUE_DHCP=1 OPENLEPUS_RESCUE_DNS=1 tools/rescue.sh
  done
  OPENLEPUS_SERVICES=native PATH="$build_dir/qemu/bin:$PATH" \
    node --test --test-concurrency=1 tests/e2e/rescue-{dns,name,lease-recovery}.test.mjs
fi
