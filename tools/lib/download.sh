#!/usr/bin/env bash
# Verify cached files too. Never publish an incomplete or unverified download.
set -euo pipefail
path=${1:?Expected a cache path}
digest=${2:?Expected a SHA-256 digest}
url=${3:?Expected a download URL}
[[ $digest =~ ^[0-9a-f]{64}$ ]] || { echo "Invalid digest for $path" >&2; exit 2; }
input=$path
if [[ ! -f $path ]]; then
  input=$(mktemp "$path.XXXXXXXX")
  trap 'rm -f -- "$input"' EXIT
  curl -fsSL --retry 3 -o "$input" -- "$url"
fi
printf '%s  %s\n' "$digest" "$input" | sha256sum --check --status - || {
  echo "Checksum failed for $path" >&2
  exit 1
}
if [[ $input != "$path" ]]; then
  mv -T "$input" "$path"
fi
