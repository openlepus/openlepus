#!/usr/bin/env bash
set -euo pipefail
# The cached SDK layer can predate dependencies in this checkout.
moon update
export OPENLEPUS_BUILD_DIR=.local/ci-image-check
moon version --all
moon check --target native,js --deny-warn --target-dir "$OPENLEPUS_BUILD_DIR"
moon -C tests/e2e/host test trace_steps_test.mbt --deny-warn
npm ci --prefix tests/e2e --ignore-scripts --no-audit --no-fund
export PATH="$PWD/tests/e2e/node_modules/.bin:$PATH"
moon build apps/dashboard --release --target js --deny-warn --target-dir "$OPENLEPUS_BUILD_DIR"
moon run apps/manager/build_pages --target-dir "$OPENLEPUS_BUILD_DIR"
moon run tools/e2e.mbtx -- browser
