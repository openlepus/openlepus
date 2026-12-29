#!/usr/bin/env bash
# Explicit public allowlist. Never include identities or provisioned media.
set -euo pipefail
paths() {
  local output=$1 directory=$2 file
  shift 2
  echo "$output<<END"
  for file in "$@"; do echo "$OPENLEPUS_BUILD_DIR/$directory/$file"; done
  echo END
}

paths programs aarch64 init device-init installed-init wired-fixture-init \
  watchdog-init board-init lepus lepus-maintenance lepus-development guest lab \
  dhcpclient-fixture netlink-fixture network lepus-dhcpd lepus-dnsd
paths pages pages '*.html' style.css '*.js' '*.gz' \
  initramfs.list shared.list board.list device.list tf.list
