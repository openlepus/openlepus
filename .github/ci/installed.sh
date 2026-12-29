#!/usr/bin/env bash
# Run both loaders against the same installation, upgrade and login contracts.
set -euo pipefail
export PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH"
export OPENLEPUS_EFI="$OPENLEPUS_RESCUE_FIRMWARE"
loader=$1

installed_profile() {
  local profile=$1 shell=--native-shell
  echo "::group::Installed $profile ($loader)"
  if [[ "$profile" == development ]]; then shell=--development-shell; fi
  moon run tools/image.mbtx -- factory "$loader" "$shell"
  moon run tools/image.mbtx -- update test-2 "$loader" "--$profile-installation"
  moon run tools/image.mbtx -- update test-3 "$loader" "--$profile-installation" "$shell"
  env "OPENLEPUS_INSTALLED_${profile^^}=1" moon run tools/e2e.mbtx -- installed-maintenance
  echo "::endgroup::"
}

case "${2:-all}" in
  maintenance|development) installed_profile "$2"; exit 0 ;;
  base|all) ;;
  *) exit 2 ;;
esac

case "$1" in
  --efi)
    moon run tools/firmware.mbtx -- http "$OPENLEPUS_EFI"
    moon run tools/firmware.mbtx -- dns "$OPENLEPUS_EFI"
    moon run tools/image.mbtx -- factory --efi
    moon run tools/e2e.mbtx -- forwarding
    moon run tools/e2e.mbtx -- setup
    moon run tools/image.mbtx -- update test-2 --efi ;;
  --direct)
    # The same direct image also supplies the media and install checks.
    moon run tools/run.mbtx -- probe direct
    export OPENLEPUS_DIRECT_EFI="$OPENLEPUS_BUILD_DIR/direct.efi"
    moon run tools/e2e.mbtx -- forwarding
    OPENLEPUS_ROUTER_CPUS=2 moon run tools/e2e.mbtx -- forwarding
    moon run tools/e2e.mbtx -- rescue ;;
  *) exit 1 ;;
esac
OPENLEPUS_UPDATE=1 OPENLEPUS_RECOVERY=1 moon run tools/e2e.mbtx -- installed

if [[ ${2:-all} == all ]]; then
  installed_profile maintenance
  installed_profile development
fi
