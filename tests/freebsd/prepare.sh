#!/usr/bin/env bash
# Only use a disposable guest tree. No guest code runs here.
set -euo pipefail
umask 077
repo=$(realpath "$(dirname "$0")/../..")
out=$repo/_build/freebsd
test -d root/rescue && test -d root/boot/kernel && test ! -L root || exit 1
test -f ../esp.img
cp -a "$out/root/." root/
cp "$out/password" .
printf 'default login admin password %s\n' "$(cat password)" >auth
cp "$repo"/tests/freebsd/{status,haltmgr} root/
cp "$repo"/tests/freebsd/{netlab,client,lease} .
mkdir -p wan
echo 'OpenLepus WAN' >wan/index.html
clang --target=aarch64-unknown-freebsd14.4 --sysroot="${FREEBSD_SYSROOT:?}" \
  -I"$repo/platform/freebsd" -ffunction-sections -fdata-sections -O2 \
  -static -fuse-ld=lld -Wl,--gc-sections "$repo/tests/freebsd/probe.c" -o root/probe
"${MAKEFS:-makefs}" -t ffs -o version=1 -s 192m web.img root
