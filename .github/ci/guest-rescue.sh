#!/usr/bin/env bash
set -euo pipefail
moon run tools/firmware.mbtx -- rescue
PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH" moon run tools/e2e.mbtx -- rescue

umask 077
identity="$OPENLEPUS_BUILD_DIR/rescue-tls"
mkdir -p "$identity"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -subj /CN=rescue.local -addext subjectAltName=DNS:rescue.local -days 1 \
  -out "$identity/cert.pem" -keyout "$identity/key.pem"
openssl x509 -in "$identity/cert.pem" -outform der -out "$identity/cert.der"
openssl pkey -in "$identity/key.pem" -outform der -out "$identity/key.der"
OPENLEPUS_RESCUE_TLS=1 moon run tools/firmware.mbtx -- rescue --efi-only
PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH" OPENLEPUS_RESCUE_TLS_TEST=1 \
  moon -C tests/e2e/host test rescue/tls_test.mbt --deny-warn
OPENLEPUS_RESCUE_TLS=1 OPENLEPUS_RESCUE_DHCP=1 OPENLEPUS_RESCUE_MDNS=1 \
  moon run tools/firmware.mbtx -- rescue --efi-only
PATH="$OPENLEPUS_BUILD_DIR/qemu/bin:$PATH" OPENLEPUS_RESCUE_MDNS_TEST=1 \
  moon -C tests/e2e/host test rescue/mdns_test.mbt --deny-warn
