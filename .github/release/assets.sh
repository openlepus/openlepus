#!/usr/bin/env bash
# Operate only on a fresh directory containing the reviewed attachments.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
if [[ $1 == stage ]]; then
  umask 077
  build=$(realpath "${OPENLEPUS_BUILD_DIR:?}")
  plug=$(realpath "${5:?app0 build directory}")
  prior=$(realpath "${6:?RC1 metadata directory}")
  mkdir -- "$2"
fi
cd "${2:?asset directory}"
version=${3:?version}
sha=${4:?commit}
[[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]]
base=${version%-rc.*}
files=(THIRD-PARTY-NOTICES.txt manifest.json "openlepus-$base-bpi-r3-linux.olup" "openlepus-$base-bpi-r3-rescue.img.gz" "openlepus-$base-esp32c2-app0.bin")
linux=${files[2]}
rescue=${files[3]}
app=${files[4]}
digest() { sha256sum "$1" | cut -d' ' -f1; }
metadata() {
  jq -n --arg sha256 "$(digest "$1")" --argjson bytes "$(stat -c %s "$1")" '{sha256:$sha256,bytes:$bytes}'
}
case "$1" in
  stage)
    [[ $version =~ ^v0\.0\.1-rc\.[1-9][0-9]*$ && $version != v0.0.1-rc.1 ]]
    [[ $sha == "$(git -C "$here" rev-parse HEAD)" ]]
    # Reuse only reviewed dependency metadata and notices from the public
    # RC1 download. Never copy its Live build or timed application.
    old=$prior/manifest.json
    notices=$prior/THIRD-PARTY-NOTICES.txt
    [[ $(digest "$old") == 414d894aefe76f63adf49874e50256998847eaa75a15524742e78d1fe5b1da9b ]]
    [[ $(digest "$notices") == 7264b0c157cd8f12a1f1b5ae516fa99ee9abf660cf29d55c6fe0f906c12ef76a ]]
    jq -r '.artifacts[].packages // {} | to_entries[] | "\(.value.sha256)  \(.key).apk"' "$old" |
      (cd "$build/apk" && sha256sum -c -)
    jq -r '.artifacts[].radio_archives // {} | to_entries[] | "\(.value)  \(.key)"' "$old" |
      (cd "${IDF_PATH:?}" && sha256sum -c -)
    [[ $(digest "$build/bpi-r3/kernel/out/arch/arm64/boot/Image") == "$(jq -r '.artifacts[] | .components.Image.sha256 // empty' "$old")" ]]
    grep -qx 'SAVED_HOTSPOT:BOOL=ON' "$plug/CMakeCache.txt"
    [[ $(git -C "$IDF_PATH" rev-parse HEAD) == "$(jq -r '.artifacts[].idf_commit // empty' "$old")" ]]
    [[ $(digest "$plug/partition_table/partition-table.bin") == df5164adef86e2e25528e7ff467f688838d319dd4515ba1a2ba41a9d35a4b73f ]]
    cmp "$plug/export/app0.bin" "$plug/plug.bin"
    cp "$plug/export/app0.bin" "$app"
    cp "$build/verification/compact-1.olup" "$linux"
    gzip -n -c "$build/verification/bpi-r3-sd.img" >"$rescue"
    efi="$build/recovery-dhcp-mdns-tls-mt7986-compact-factory"
    board=$(node "$here/inspect.mjs" "$rescue" "$linux" "$efi.efi")
    read -r pin _ <"$here/../../platform/boards/bpi-r3/compact-release.sha256"
    archive="$build/bpi-r3/firmware/compact-$pin.tar.gz"
    [[ $(digest "$archive") == "$pin" ]]
    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"' EXIT
    tar -xzf "$archive" -C "$tmp" bpi-r3-sd/licenses
    {
      sed -e '1s/ Live//' -e "s/^OpenLepus v0.0.1-rc.1 /OpenLepus $version /" \
        -e 's/ The Live FIT relies.*$/ The Rescue image includes Compact boot firmware and EFI notices below./' "$notices"
      for dir in "$tmp/bpi-r3-sd/licenses" "$efi.licenses"; do
        (cd "$dir" && find . -type f -print0 | sort -z | while IFS= read -r -d '' path; do
          printf '\n\n--- %s/%s ---\n' "${dir##*/}" "${path#./}"
          cat "$path"
        done)
      done
    } >THIRD-PARTY-NOTICES.txt
    jq --arg version "$version" --arg sha "$sha" --arg app "$app" --arg linux "$linux" --arg rescue "$rescue" \
       --argjson board "$board" --argjson image "$(metadata "$rescue")" --argjson system "$(metadata "$linux")" \
       --argjson plug "$(metadata "$app")" --argjson elf "$(metadata "$plug/plug.elf")" \
       --argjson notices "$(metadata THIRD-PARTY-NOTICES.txt)" -f "$here/install.jq" "$old" >manifest.json
    sha256sum "${files[@]}" >SHA256SUMS
    bash "$here/assets.sh" verify . "$version" "$sha" "$(digest SHA256SUMS)"
    sha256sum SHA256SUMS
    ;;
  verify)
    [[ $(find . -mindepth 1 -maxdepth 1 | wc -l) == 6 ]]
    for file in SHA256SUMS "${files[@]}"; do
      [[ -s $file && -f $file && ! -L $file ]]
    done
    [[ $(sha256sum SHA256SUMS | cut -d' ' -f1) == "${5:?approved SHA256SUMS digest}" ]]
    # Compute the expected list ourselves. Never follow paths from a checksum file.
    sha256sum "${files[@]}" | cmp - SHA256SUMS
    board=$(node "$here/inspect.mjs" "$rescue" "$linux")
    mode=$(node --input-type=module - "$app" <<'JS'
import { readFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import assert from 'node:assert/strict'
const app = readFileSync(process.argv[2])
assert(app.length <= 0x2d0000 && app[0] === 0xe9 && app.readUInt16LE(12) === 12)
assert(app[23] === 1 && app.readUInt32LE(32) === 0xabcd5432)
assert(app.subarray(80, 85).equals(Buffer.from('plug\0')))
assert(createHash('sha256').update(app.subarray(0, -32)).digest().equals(app.subarray(-32)))
assert(app.includes('X-OpenLepus-Recovery'))
if (app.includes('30-minute recovery test') && app.includes('TRIAL expired')) {
  console.log('recovery rehearsal')
} else {
  assert(app.includes('OpenLepus persistent app0') && !app.includes('TRIAL expired'))
  console.log('persistent')
}
JS
)
    jq -e --arg mode "$mode" --argjson board "$board" --arg app "$app" --arg rescue "$rescue" --arg linux "$linux" '
      .artifacts[$rescue].layout == $board and .artifacts[$linux].requires == $rescue and
      .artifacts[$app].app0.mode == $mode and
      .corresponding_sources.compact.sha256 == "60d5bd059295a8f7e019ac1df47aa10291910f9fecb4f284f38d2479deff0e99"
    ' manifest.json >/dev/null
    jq -e --arg version "$version" --arg sha "$sha" \
      '.version == $version and .integrated_commit == $sha and
       (.artifacts | length == 3) and (.corresponding_sources | length == 10)' manifest.json >/dev/null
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
