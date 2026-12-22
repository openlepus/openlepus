#!/usr/bin/env bash
set -euo pipefail
stage=_build/freebsd/work
rm -rf "$stage"
mkdir -p "$stage"/apps/daemons/httpd
cp -R libs services "$stage/"
cp apps/daemons/moon.mod "$stage/apps/daemons/"
cp -R apps/daemons/httpd/{proxy,protocol,auth,transport} platform/freebsd/channel "$stage/apps/daemons/httpd/"
cp -R platform/freebsd/router "$stage/"
echo 'members = ["./apps/daemons", "./libs/model", "./libs/web", "./services", "./router"]' > "$stage/moon.work"
cd "$stage"
moon fmt --check router apps/daemons/httpd/channel
moon check router --target llvm --deny-warn
