#!/usr/bin/env bash
# Operate only on a fresh directory containing the five reviewed attachments.
set -euo pipefail
export LC_ALL=C
cd "${2:?asset directory}"
version=${3:?version}
sha=${4:?commit}
[[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]]
base=${version%-rc.*}
files=(THIRD-PARTY-NOTICES.txt manifest.json "openlepus-$base-bpi-r3-live.itb" "openlepus-$base-esp32c2-app0.bin")
case "$1" in
  verify)
    [[ $(find . -mindepth 1 -maxdepth 1 | wc -l) == 5 ]]
    [[ $(sha256sum SHA256SUMS | cut -d' ' -f1) == "${5:?approved SHA256SUMS digest}" ]]
    # Compute the expected list ourselves. Never follow paths from a checksum file.
    sha256sum "${files[@]}" | cmp - SHA256SUMS
    jq -e --arg version "$version" --arg sha "$sha" \
      '.version == $version and .integrated_commit == $sha and
       (.artifacts | length == 2) and (.corresponding_sources | length > 0)' manifest.json >/dev/null
    for f in "${files[0]}" "${files[@]:2}"; do
      jq -e --arg f "$f" --arg hash "$(sha256sum "$f" | cut -d' ' -f1)" --argjson size "$(stat -c %s "$f")" \
        '(if $f=="THIRD-PARTY-NOTICES.txt" then .notices else .artifacts[$f] end)
         | .sha256 == $hash and .bytes == $size' manifest.json >/dev/null
    done
    ;;
  promote)
    [[ $version != "$base" ]]
    # Firmware bytes and names stay fixed throughout one release train.
    sed -i "s/^OpenLepus $version /OpenLepus $base /" THIRD-PARTY-NOTICES.txt
    jq --arg base "$base" --arg hash "$(sha256sum THIRD-PARTY-NOTICES.txt | cut -d' ' -f1)" \
       --argjson size "$(stat -c %s THIRD-PARTY-NOTICES.txt)" \
       '.version=$base | .stage="stable" | .notices={sha256:$hash,bytes:$size} |
        .release_notes=("https://github.com/openlepus/openlepus/releases/tag/" + $base +
          " — Verify the hardware and recovery prerequisites before use.")' manifest.json >manifest.tmp
    mv manifest.tmp manifest.json
    sha256sum "${files[@]}" >SHA256SUMS
    ;;
  *) exit 2 ;;
esac
