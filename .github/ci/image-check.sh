#!/usr/bin/env bash
set -euo pipefail
export OPENLEPUS_BUILD_DIR=.local/ci-image-check
moon version --all
moon check --target llvm,wasm-gc --deny-warn --target-dir "$OPENLEPUS_BUILD_DIR"
moon -C tests/e2e/host test trace_steps_test.mbt --deny-warn
npm ci --prefix tests/e2e --ignore-scripts --no-audit --no-fund
moon build apps/dashboard --target wasm-gc --deny-warn --target-dir "$OPENLEPUS_BUILD_DIR"
moon run apps/manager/build_pages --target-dir "$OPENLEPUS_BUILD_DIR"
moon run tools/e2e.mbtx -- browser
