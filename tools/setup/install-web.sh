#!/usr/bin/env bash
# Use the same lockfile and installation policy locally, on runners and in Docker.
set -euo pipefail
exec npm ci --prefix "${1:-tests/e2e}" --ignore-scripts --no-audit --no-fund
