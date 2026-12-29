#!/usr/bin/env bash
# Build and test in the same checkout, using each image only for its own stage.
set -euo pipefail
suite=${1:?expected image-check or system-image-check}
run_stage() {
  local stage=$1
  shift
  docker run --rm --init "$@" --volume "$PWD:/workspace" --workdir /workspace \
    "openlepus-ci:$stage" bash ".github/ci/$suite.sh" "$stage"
}

run_stage build
run_stage browser --shm-size 1g
