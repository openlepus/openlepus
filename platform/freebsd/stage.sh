#!/usr/bin/env bash
# Assemble adapters and shared, unmodified MoonBit files outside the Linux workspace.
set -euo pipefail
src=platform/freebsd
stage=_build/freebsd/work
rm -rf "$stage"
daemons=$stage/apps/daemons
mkdir -p "$daemons/httpd/channel"
cp -R libs services "$stage/"
cp apps/daemons/moon.mod "$daemons/"
cp -R apps/daemons/httpd/{proxy,protocol,transport} "$daemons/httpd/"
cp -R apps/daemons/httpd/channel/. "$daemons/httpd/channel/"
cp "$src"/{binding.mbt,lan_wbtest.mbt} "$daemons/httpd/channel/"
cp "$src/ipc.c" "$daemons/httpd/channel/unix.c"
cp -R "$src"/{dhcpd,dnsd} "$daemons/"
cp "$src/subnet.mbt" "$daemons/dhcpd/"
cp "$src/subnet.mbt" "$daemons/dnsd/"
mkdir -p "$daemons/internal"
cp -R apps/daemons/internal/dhcp_worker "$daemons/internal/"
cp -R apps/daemons/dnsd/server "$daemons/dnsd/"
cp -R "$src/router" "$stage/"
mkdir -p "$stage/apps/manager"
cp -R apps/manager/{moon.mod,management} "$stage/apps/manager/"
echo 'members = ["./apps/manager", "./apps/daemons", "./libs/model", "./libs/web", "./services", "./router"]' > "$stage/moon.work"
cd "$stage"
targets=(router apps/daemons/{httpd/channel,dhcpd,dnsd})
moon fmt --check "${targets[@]}"
moon check "${targets[@]}" --target llvm --deny-warn
