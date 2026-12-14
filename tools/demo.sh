#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
moon build apps/dashboard --target wasm-gc
exec moon run apps/manager --target native
