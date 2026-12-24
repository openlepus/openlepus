#!/usr/bin/env bash
set -euo pipefail

# Use Ubuntu sources for host distribution packages. Keep the runner's mirror and
# signing keys without refreshing unrelated third-party repositories.
sources=/etc/apt/sources.list.d/ubuntu.sources
if [[ ! -s "$sources" ]]; then
  echo "Missing Ubuntu runner package sources at $sources" >&2
  exit 1
fi
exec sudo apt-get -o Acquire::Retries=3 \
  -o Dir::Etc::sourcelist="$sources" -o Dir::Etc::sourceparts=- "$@"
