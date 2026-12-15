#!/usr/bin/env bash
# Both passes reuse the same kernel and initramfs files, with fresh test disks.
set -euo pipefail
unset OPENLEPUS_EFI OPENLEPUS_UBOOT OPENLEPUS_BROWSER_INSTALL
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
images=("$build_dir/kernel/out/arch/arm64/boot/Image" "$build_dir"/{kernel/initramfs,lab,admin/router,wired/router,wired/identity,wired/boot}.cpio)
manifest=$(mktemp)
trap 'rm -f "$manifest"' EXIT
sha256sum "${images[@]}" | tee "$manifest"

case ${1:-} in
  --quick) export OPENLEPUS_TEST_MODE=quick ;;
  --compare|"") export OPENLEPUS_TEST_MODE=full ;;
  *) echo "Usage: $0 [--compare|--quick]" >&2; exit 2 ;;
esac

suite() {
  local label=$1 start=$SECONDS
  export OPENLEPUS_TEST_EMULATOR=$label
  qemu-system-aarch64 --version
  sha256sum -c "$manifest"
  node --test tests/e2e/forwarding.test.mjs
  if [[ $OPENLEPUS_TEST_MODE == quick ]]; then
    node --test --test-concurrency=2 tests/e2e/guest.test.mjs tests/e2e/routing.test.mjs
  else
    node --test tests/e2e/guest.test.mjs
    node --test tests/e2e/routing.test.mjs
  fi
  sha256sum -c "$manifest"
  echo "$label $OPENLEPUS_TEST_MODE system tests $((SECONDS-start)) s" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
}

test -x "$build_dir/qemu/bin/qemu-system-aarch64"
if [[ ${1:-} == --compare ]]; then
  baseline=$(qemu-system-aarch64 --version)
  pinned=$("$build_dir/qemu/bin/qemu-system-aarch64" --version)
  if [[ "$baseline" == "$pinned" ]]; then
    echo "Select a different baseline qemu-system-aarch64 on PATH" >&2
    exit 2
  fi
  suite baseline
fi
export PATH="$build_dir/qemu/bin:$PATH"
suite pinned
