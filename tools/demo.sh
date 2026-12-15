#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
moon build apps/dashboard --target-dir "$build_dir"
exec moon run apps/manager --target-dir "$build_dir"
