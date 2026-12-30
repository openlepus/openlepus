#!/usr/bin/env bash
# Compute one cumulative range for both channels without access to GitHub writes.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
target=$(git rev-parse --verify "${1:?commit}^{commit}")
out=${2:?output directory}
mkdir -p "$out"
out=$(realpath "$out")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
git tag --merged "$target" --sort=-version:refname >"$tmp/tags"
base=$(awk '/^v[0-9]+\.[0-9]+\.[0-9]+$/ {print; exit}' "$tmp/tags")
config="$tmp/.releaserc.json"
if [[ -z $base ]]; then
  # v0 is the hardware milestone. The first planned stable version is 0.0.1.
  base=v0
  grep -qx v0 "$tmp/tags"
  jq '.plugins[0][1].releaseRules = [{"type":"*","release":"patch"}]' "$here/config.json" >"$config"
else
  cp "$here/config.json" "$config"
fi
baseline=$(git rev-parse "refs/tags/$base^{commit}")
local_tag=$base
if [[ $base == v0 ]]; then local_tag=v0.0.0; fi

# Only the stable baseline is visible in this local mirror. An RC (even one
# pointing at target itself) cannot truncate the range or suppress promotion.
git init -q --bare -b main "$tmp/mirror.git"
git -C "$tmp/mirror.git" fetch -q --no-tags "$(git rev-parse --show-toplevel)" "$target:refs/heads/main"
git -C "$tmp/mirror.git" tag "$local_tag" "$baseline"
git clone -q --no-tags --no-checkout -b main "$tmp/mirror.git" "$tmp/work"
cp "$config" "$tmp/work/.releaserc.json"
ln -s "$here/node_modules" "$tmp/work/node_modules"
(
  cd "$tmp/work"
  git remote set-url origin "file://$tmp/mirror.git"
  # The only writes Semantic Release makes are to the disposable repository.
  env -i HOME="$tmp" PATH="$PATH" NO_COLOR=1 node_modules/.bin/semantic-release --no-ci
) >"$tmp/log" 2>&1 || { tail -40 "$tmp/log" >&2; exit 1; }
if [[ ! -s $tmp/work/CHANGELOG.md ]]; then
  echo "No releasable changes since $base." >"$out/CHANGELOG.md"
  exit 0
fi
stable=$(git -C "$tmp/work" tag --points-at "$target")
[[ $stable =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
last=$(git tag -l "$stable-rc.*" --sort=-version:refname | awk '/-rc\.[0-9]+$/ {print; exit}')
number=1
if [[ -n $last ]]; then number=$(( ${last##*.} + 1 )); fi
rc="$stable-rc.$number"
# Restore public links after generating notes against the local mirror.
sed -E "s@https?:/+[^ )]+/mirror/(commit|issues|compare|pull)/@https://github.com/openlepus/openlepus/\\1/@g; s|compare/$local_tag\\.\\.\\.|compare/$base...|g" \
  "$tmp/work/CHANGELOG.md" >"$out/CHANGELOG.md"
if grep -Fq "$tmp" "$out/CHANGELOG.md"; then exit 1; fi
jq -n --arg base "$base" --arg sha "$target" --arg stable "$stable" --arg rc "$rc" \
  '{base:$base,sha:$sha,stable:$stable,rc:$rc}' | tee "$out/plan.json"
