#!/usr/bin/env bash
# Package an observer and optional counted owner outside the source build.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
. tools/lib/build-dir.sh
base=$build_dir
bench=$PWD/tests/service-bench
mode=${1:-counted}
[[ $mode == plain || $mode == counted ]] || { echo "Expected plain or counted" >&2; exit 2; }
out="$bench/_build/$mode"
mkdir -p "$out"
tmp=$(mktemp -d "$out/work.XXXXXXXX")
trap 'rm -r -- "$tmp"' EXIT
export TMPDIR=$tmp OPENLEPUS_BUILD_DIR="$tmp/build" BENCH_MODE=$mode
mkdir -p "$tmp/src" "$tmp/build/kernel"
ln -s "$base/kernel/out" "$tmp/build/kernel/out"
cp "$base"/*.deb "$tmp/build/"
# Include local source edits for pre-commit comparisons. Ignore private builds.
git ls-files -co --exclude-standard -z -- moon.work apps libs services platform tools assets |
  tar -cf - --null -T - | tar -xf - -C "$tmp/src"
cp "$bench/probe.c" "$tmp/src/"
(
  cd "$tmp/src"
  patch -s -p1 < "$bench/observer.patch"
  if [[ $mode == counted ]]; then
    patch -s -p1 < "$bench/wakeups.patch"
  fi
  moon run tools/arm64.mbtx --target-dir "$tmp/tool" -- "$(command -v moon)" guest
)
# Keep the same credentials, root assets and all other binaries in both arms.
archive="$base/kernel/out/usr/gen_init_cpio"
if [[ $mode == counted ]]; then
  sed 's@^file /network [^ ]* @file /network ${COUNTED_OWNER} @' "$base/wired/list" >"$tmp/root.list"
  COUNTED_OWNER="$tmp/build/aarch64/network" LAB_ROOT="$base" OPENLEPUS_BUILD_DIR="$base" \
    "$archive" -t 0 -o "$tmp/root.cpio" "$tmp/root.list"
else
  cp "$base/wired/router.cpio" "$tmp/root.cpio"
fi
echo 'file /x3 ${OPENLEPUS_BUILD_DIR}/x3 0755 0 0' >"$tmp/observer.list"
"$archive" -t 0 -o "$tmp/observer.cpio" "$tmp/observer.list"
# Never write a copy of the provisioned boot archive into the repository.
mv "$tmp/root.cpio" "$tmp/observer.cpio" "$out/"
if [[ ! -e "$bench/_build/blank.ext4" ]]; then
  mkfs.ext4 -q -F -E lazy_itable_init=0,lazy_journal_init=0 "$bench/_build/blank.ext4" 24M
fi
