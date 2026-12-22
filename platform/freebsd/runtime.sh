#!/usr/bin/env bash
set -euo pipefail
out=_build/freebsd
mkdir -p "$out/runtime"
cp "$MOON_HOME"/lib/runtime/*.c "$out/runtime/"
patch -d "$out/runtime" -p0 --fuzz=0 <platform/freebsd/runtime.patch
for unit in backtrace c_buffer env event_bus fd_util fs io_unix kqueue process runtime signal socket stdio sync_io thread_pool utf; do
  clang --target=aarch64-unknown-freebsd14.4 --sysroot="$FREEBSD_SYSROOT" \
    -I"$MOON_HOME/include" -DBSD=1 -O2 -fwrapv -fno-strict-aliasing \
    -ffunction-sections -fdata-sections -c "$out/runtime/$unit.c" -o "$out/runtime/$unit.o"
done
