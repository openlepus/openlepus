#!/usr/bin/env bash
# Set a one-shot recovery request on a new, offline copy of this board.
set -euo pipefail
umask 077
source_image=${1:?pass an offline OpenLepus image and a new destination}
target=${2:?pass a new destination}
[[ -f $source_image && ! -e $target && ! -L $target ]]
[[ $(stat -c %s "$source_image") == 202375168 ]]
[[ $(dd if="$source_image" bs=4 skip=$((145*1024*1024/4)) count=1 status=none) == OLST ]]
cp --sparse=always --reflink=auto "$source_image" "$target"
printf 'ROK!' | dd of="$target" bs=512 seek=9 conv=notrunc,fsync status=none
