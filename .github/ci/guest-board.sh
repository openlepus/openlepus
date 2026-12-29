#!/usr/bin/env bash
set -euo pipefail
# Preserve separate provisioning for production cards and the SD lab.
build_card() {
  moon run tools/image.mbtx -- device "$@"
  moon run tools/image.mbtx -- bpi-r3 "$@"
}

case "$1" in
  sd)
    build_card
    moon run tools/e2e.mbtx -- bpi-r3-dashboard
    moon run tools/e2e.mbtx -- bpi-r3-lan

    build_card --tf-local
    OPENLEPUS_BPI_R3_TARGET=tf-local moon run tools/e2e.mbtx -- bpi-r3-identity
    OPENLEPUS_BPI_R3_TARGET=tf-local moon run tools/e2e.mbtx -- bpi-r3-operations

    build_card --tf-local --native-shell
    OPENLEPUS_BPI_R3_TARGET=tf-local moon run tools/e2e.mbtx -- bpi-r3-production-uart
    OPENLEPUS_BPI_R3_TARGET=tf-local-native-shell moon run tools/e2e.mbtx -- bpi-r3-tf-maintenance
    ;;
  hardware)
    (
      umask 077
      macs="$RUNNER_TEMP/bpi-r3.macs"
      for index in {1..8}; do
        printf '02:'
        openssl rand -hex 5 | sed 's/../&:/g; s/:$//'
      done > "$macs"
      moon run tools/image.mbtx -- device --hardware
      moon run tools/image.mbtx -- bpi-r3 --hardware "$macs"
      OPENLEPUS_BPI_R3_TARGET=hardware moon run tools/e2e.mbtx -- bpi-r3-dashboard
      OPENLEPUS_BPI_R3_TARGET=hardware moon run tools/e2e.mbtx -- bpi-r3-lan
      OPENLEPUS_BPI_R3_TARGET=hardware moon run tools/e2e.mbtx -- bpi-r3-production-uart
      moon run tools/image.mbtx -- device --hardware --native-shell
      moon run tools/image.mbtx -- bpi-r3 --hardware "$macs" --native-shell
      moon run tools/e2e.mbtx -- bpi-r3-native-shell
      moon run tools/e2e.mbtx -- bpi-r3-native-wan
    )
    build_card --watchdog
    moon run tools/e2e.mbtx -- bpi-r3-watchdog
    ;;
  efi)
    moon run tools/firmware.mbtx -- rescue --efi-only
    moon run tools/image.mbtx -- bpi-r3 --tf-local --rescue
    OPENLEPUS_BPI_R3_TARGET=tf-local-rescue moon run tools/e2e.mbtx -- bpi-r3-rescue
    moon run tools/image.mbtx -- bpi-r3 --rescue
    OPENLEPUS_BPI_R3_TARGET=rescue moon run tools/e2e.mbtx -- bpi-r3-dashboard
    OPENLEPUS_BPI_R3_TARGET=rescue moon run tools/e2e.mbtx -- bpi-r3-rescue
    moon run tools/e2e.mbtx -- bpi-r3-compact
    ;;
  peer)
    umask 077
    peer="$OPENLEPUS_BUILD_DIR/peer"
    mkdir -p "$peer/packages"
    bash tools/setup/alpine-packages.sh "$peer" "$peer/packages" busybox musl
    moon run tools/showcase.mbtx -- peer
    ;;
  uboot)
    moon run tools/firmware.mbtx -- rescue --uboot
    moon run tools/image.mbtx -- bpi-r3 --uboot-rescue
    export OPENLEPUS_BPI_R3_TARGET=uboot-rescue
    moon run tools/e2e.mbtx -- bpi-r3-dashboard
    moon run tools/e2e.mbtx -- bpi-r3-rescue
    ;;
  *) exit 2 ;;
esac
