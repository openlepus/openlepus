#!/usr/bin/env bash
set -euo pipefail
moon update
export OPENLEPUS_BUILD_DIR=.local/ci-image-check
case "$1" in
  build)
    test ! -d /node_modules/playwright-core
    if command -v google-chrome || command -v node; then exit 1; fi
    clang --version | grep -F "clang version 21."
    moon build apps/dashboard --release --target js --deny-warn --target-dir "$OPENLEPUS_BUILD_DIR"
    moon run apps/manager/build_pages --target-dir "$OPENLEPUS_BUILD_DIR"
    ;;
  browser)
    test -d /node_modules/playwright-core
    moon run tools/e2e.mbtx -- browser
    ;;
  *) exit 2 ;;
esac
