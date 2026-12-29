#!/usr/bin/env bash
set -euo pipefail
e2e() {
  PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH" moon run tools/e2e.mbtx -- "$@"
}

direct_efi() {
  OPENLEPUS_EFI="$OPENLEPUS_RESCUE_FIRMWARE" OPENLEPUS_DIRECT_EFI="$OPENLEPUS_BUILD_DIR/$1.efi" e2e "$2"
}

if [[ $SUITE == efi || $SUITE == all ]]; then
  bash .github/ci/installed.sh --efi
  if [[ $SUITE == efi ]]; then exit 0; fi
fi

moon run tools/image.mbtx -- factory --direct
if [[ $SUITE != install ]]; then moon run tools/image.mbtx -- update test-2 --direct; fi

if [[ $SUITE == boot || $SUITE == all ]]; then
  bash .github/ci/installed.sh --direct
  moon run tools/image.mbtx -- factory --direct --lab-reference
  moon run tools/image.mbtx -- update test-2 --direct --lab-reference
  OPENLEPUS_LAB_REFERENCE=1 OPENLEPUS_UPDATE=1 OPENLEPUS_RECOVERY=1 direct_efi direct lab-reference
fi

case "$SUITE" in
  all|media|media-checks)
    moon run tools/firmware.mbtx -- rescue --media-test
    case "$SUITE" in
      all) e2e media ;;
      media) e2e media-writes ;;
      media-checks) e2e media-checks ;;
    esac ;;
esac
if [[ $SUITE == media || $SUITE == all ]]; then
  moon run tools/build.mbtx -- arm64 media-probe
  e2e media-probe
  moon run tools/run.mbtx -- probe rescue
fi

if [[ $SUITE == install || $SUITE == all ]]; then
  moon run tools/image.mbtx -- update test-2 --direct --pad-test
  moon run tools/run.mbtx -- probe recovery
  OPENLEPUS_RESCUE_DEDICATED=1 direct_efi recovery dedicated-rescue
  OPENLEPUS_BROWSER_INSTALL=1 OPENLEPUS_UPDATE=1 direct_efi recovery firmware
fi
