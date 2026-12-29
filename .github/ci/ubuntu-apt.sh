#!/usr/bin/env bash
set -euo pipefail

# Use Ubuntu sources for host distribution packages. Keep the runner's mirror and
# signing keys without refreshing unrelated third-party repositories.
sources=/etc/apt/sources.list.d/ubuntu.sources
if [[ ! -s "$sources" ]]; then
  echo "Missing Ubuntu runner package sources at $sources" >&2
  exit 1
fi
# Additional groups are needed only after cache lookup or for the board lab.
if [[ $1 == add ]]; then
  shift
  list=$(bash tools/setup/ubuntu-host.sh "$@")
  mapfile -t packages <<< "$list"
  set -- install -y --no-install-recommends "${packages[@]}"
fi
exec sudo apt-get -o Acquire::Retries=3 \
  -o Dir::Etc::sourcelist="$sources" -o Dir::Etc::sourceparts=- "$@"
