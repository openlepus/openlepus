#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=${1:?plan directory}
mode=${MODE:?}
rc=${CANDIDATE:?}
[[ $rc =~ ^v[0-9]+\.[0-9]+\.[0-9]+-rc\.[1-9][0-9]*$ && $DIGEST =~ ^[a-f0-9]{64}$ ]]
base=$(jq -er .stable "$out/plan.json")
sha=$(jq -er .sha "$out/plan.json")
[[ $base == "${rc%-rc.*}" ]]
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
assets="$tmp/assets"
mkdir "$assets"
gh release view "$rc" --json body,isDraft,isPrerelease,targetCommitish,assets >"$tmp/input"
jq -e --arg sha "$sha" '.targetCommitish==$sha and (.assets|length)==6' "$tmp/input" >/dev/null
case "$mode" in
  prerelease)
    [[ $rc == "$(jq -r .rc "$out/plan.json")" ]]
    jq -e '.isDraft' "$tmp/input" >/dev/null
    dest=$rc
    flags=(--prerelease --latest=false)
    ;;
  stable)
    jq -e '(.isDraft|not) and .isPrerelease' "$tmp/input" >/dev/null
    [[ $(git rev-parse "refs/tags/$rc^{commit}") == "$sha" ]]
    dest=$base
    flags=(--prerelease=false --latest)
    ;;
  *) exit 2 ;;
esac
for workflow in ci.yml guest.yml; do
  gh run list --workflow "$workflow" --branch main --commit "$sha" --event push --limit 1 \
    --json conclusion | jq -e '.[0].conclusion=="success"' >/dev/null
done
gh release download "$rc" --dir "$assets"
bash "$here/assets.sh" verify "$assets" "$rc" "$sha" "$DIGEST"
# Rehearsal builds exercise packaging only. The actual plug build must
# complete the attended return to Safeboot before release review.
if ! jq -e --arg plug "openlepus-$base-esp32c2-app0.bin" '.artifacts[$plug].app0.mode == "persistent"' "$assets/manifest.json" >/dev/null; then
  echo "The attended recovery rehearsal cannot be published." >&2
  exit 1
fi
# Only fetch versioned public sources from our archive, without credentials.
jq -er '.corresponding_sources[] | [.url,.sha256] | @tsv' "$assets/manifest.json" |
  while IFS=$'\t' read -r url hash; do
    [[ $url == https://github.com/openlepus/openlepus-firmware/releases/download/firmware-v0.0.1-rc.2/bpi-r3-source.tar.gz || $url =~ ^https://github.com/openlepus/openlepus-sources/releases/download/[a-z0-9._+-]+/[a-z0-9._+-]+\.tar$ ]]
    curl -q -fsSL --proto '=https' --retry 3 --max-time 300 -o "$tmp/source" "$url"
    [[ $(sha256sum "$tmp/source" | cut -d' ' -f1) == "$hash" ]]
  done
if [[ $mode == stable ]]; then
  bash "$here/assets.sh" promote "$assets" "$rc" "$sha"
fi
digest=$(sha256sum "$assets/SHA256SUMS" | cut -d' ' -f1)
bash "$here/assets.sh" verify "$assets" "$dest" "$sha" "$digest"
# Preserve reviewed operator instructions and replace only our generated history.
jq -r .body "$tmp/input" | tr -d '\r' | sed '/^<!-- generated changes -->/,$d' >"$tmp/body"
grep -Fq "$DIGEST" "$tmp/body"
if [[ $mode == stable ]]; then
  jq -Rs -r --arg rc "$rc" --arg dest "$dest" --arg old "$DIGEST" --arg new "$digest" \
    -f "$here/stable.jq" "$tmp/body" >"$tmp/stable"
  mv "$tmp/stable" "$tmp/body"
fi
{
  echo
  echo '<!-- generated changes -->'
  sed "/^## /s/${base#v}/${dest#v}/g" "$out/RELEASE_NOTES.md"
} >>"$tmp/body"
[[ $(wc -c <"$tmp/body") -lt 125000 ]]
if git ls-remote --exit-code --tags origin "refs/tags/$dest" >/dev/null; then
  echo "Tag $dest already exists" >&2
  exit 1
else
  [[ $? == 2 ]]
fi
if [[ $mode == stable ]]; then
  gh release create "$dest" --draft --target "$sha" --title "OpenLepus $dest" --notes-file "$tmp/body" "$assets"/*
fi
# Recheck the exact draft immediately before publication.
gh release view "$dest" --json isDraft,targetCommitish,assets |
  jq -e --arg sha "$sha" '.isDraft and .targetCommitish==$sha and (.assets|length)==6' >/dev/null
gh release download "$dest" --dir "$tmp/draft"
diff -qr "$assets" "$tmp/draft"
gh release edit "$dest" --target "$sha" --notes-file "$tmp/body" --draft=false "${flags[@]}"
gh release view "$dest" --json isDraft,isPrerelease,assets,body |
  jq -e --arg mode "$mode" --arg digest "$digest" \
    '(.isDraft|not) and (.isPrerelease==($mode=="prerelease")) and
     (.assets|length)==6 and (.body|contains($digest) and contains("## Changelog"))' >/dev/null
[[ $(gh api "repos/$GITHUB_REPOSITORY/commits/$dest" --jq .sha) == "$sha" ]]
mkdir "$tmp/public"
for file in "$assets"/*; do
  name=${file##*/}
  curl -q -fsSL --proto '=https' --retry 3 --retry-all-errors --max-time 180 \
    "https://github.com/$GITHUB_REPOSITORY/releases/download/$dest/$name" -o "$tmp/public/$name"
done
diff -qr "$assets" "$tmp/public"
echo "Verified $dest at $sha. SHA256SUMS digest $digest" >>"$GITHUB_STEP_SUMMARY"
