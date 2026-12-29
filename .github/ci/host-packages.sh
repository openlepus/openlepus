#!/usr/bin/env bash
set -euo pipefail
work="$RUNNER_TEMP/host-plan"
cache="$RUNNER_TEMP/host-debs"
apt=(bash .github/ci/ubuntu-apt.sh)
if [[ $1 == plan ]]; then
  mkdir -p "$work"
  bash tools/setup/ubuntu-host.sh "$PROFILE" > "$work/packages"
  mapfile -t packages < "$work/packages"
  "${apt[@]}" update -qq
  # Resolve against signed metadata before restoring any bytes.
  "${apt[@]}" --print-uris -o Acquire::ForceHash=sha256 install -y --no-install-recommends "${packages[@]}" |
    awk '$2 ~ /^[a-zA-Z0-9+~._%:-]+\.deb$/ && $4 ~ /^SHA256:[a-f0-9]+$/ && length($4)==71 {print substr($4,8), $2}' |
    LC_ALL=C sort > "$work/manifest"
  if [[ -s "$work/manifest" ]]; then
    echo "digest=$(sha256sum "$work/manifest" | cut -d' ' -f1)" >> "$GITHUB_OUTPUT"
  fi
  exit 0
fi
[[ $1 == install ]]
mapfile -t packages < "$work/packages"
# Never give root the restored directory. Stage only current files, and
# verify each copy before allowing APT to reuse it, even on exact hits.
archives="$work/archives"
mkdir -p "$archives/partial"
hits=0
while read -r sha name; do
  if [[ -f "$cache/$name" && ! -L "$cache/$name" ]] &&
     cp "$cache/$name" "$archives/$name" &&
     echo "$sha  $archives/$name" | sha256sum --check --status; then
    ((++hits))
  else
    rm -f "$archives/$name"
  fi
done < "$work/manifest"
echo "Host packages reused: $hits / $(wc -l < "$work/manifest")" | tee -a "$GITHUB_STEP_SUMMARY"
install_args=(-o "Dir::Cache::archives=$archives" install -y --no-install-recommends)
"${apt[@]}" --download-only "${install_args[@]}" "${packages[@]}"
# Save only the planned public archives, without any stale fallback files.
if [[ -e $cache || -L $cache ]]; then mv "$cache" "$work/old"; fi
mkdir "$cache"
while read -r sha name; do
  cp "$archives/$name" "$cache/$name"
done < "$work/manifest"
"${apt[@]}" "${install_args[@]}" "${packages[@]}"
