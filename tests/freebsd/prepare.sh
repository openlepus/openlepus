#!/usr/bin/env bash
# Only use a disposable guest tree. No guest code runs here.
set -euo pipefail
umask 077
repo=$(realpath "$(dirname "$0")/../..")
out=$repo/_build/freebsd
test -d root/rescue && test -d root/boot/kernel && test ! -L root || exit 1
test -f ../esp.img
cp -a "$out/root/." root/
# A private build umask must not block the unprivileged guest HTTP worker
# from traversing / to reach the manager socket. Keep the scratch parent private.
chmod 0755 root
cp "$repo"/tests/freebsd/{status,haltmgr} root/
cp "$repo"/tests/freebsd/{netlab,client,lease} .
mkdir -p wan
# BusyBox logs the path without query parameters. Give each phase its own URL.
for phase in baseline trial43 mgrdown43 trial44 mgrdown44 rollbackWithoutManager; do
  echo "OpenLepus WAN" >"wan/$phase"
done
clang --target=aarch64-unknown-freebsd14.4 --sysroot="${FREEBSD_SYSROOT:?}" \
  -I"$repo/platform/freebsd" -ffunction-sections -fdata-sections -O2 \
  -static -fuse-ld=lld -Wl,--gc-sections "$repo/tests/freebsd/probe.c" -o root/probe
"${MAKEFS:-makefs}" -t ffs -o version=1 -s 192m web.img root
