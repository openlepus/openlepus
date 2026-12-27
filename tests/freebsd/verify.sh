#!/usr/bin/env bash
# Run from the disposable lab directory after netlab has started.
set -euo pipefail
here=$(dirname "$(realpath "$0")")
send() {
  printf '%s\r' "$1" | socat -t 1 - UNIX-CONNECT:console.sock
}
expect() {
  for ((i=0; i<120; ++i)); do
    if grep -aFq "$1" boot.log; then return; fi
    if [[ -n ${2:-} ]]; then send "$2"; fi
    sleep 1
  done
  tail -30 boot.log
  exit 1
}
expect 'Enter full pathname'
send ''
sleep 1
send '/bin/sh /start'
sleep 6
expect 'DROP pid=' '/bin/sh /status'
send $'/probe 1 2\r/probe 0 2\r/probe 0 3\r/probe 1 3\rROLE=2 /router\r/bin/sh /status'
expect 'role lock: Resource temporarily unavailable'
expect 'PEER controller <- manager DENY'
expect 'connect: Permission denied'
grep -aEq 'PEER manager <- httpd DENY .*uid=65534 ' boot.log
grep -aEq 'PEER manager <- httpd DENY .*uid=0 ' boot.log
nsenter -t "$(cat ns.pid)" -U -n -m --preserve-credentials -w"$PWD" \
  moon run "$here/../../tools/e2e.mbtx" -- freebsd-router "$(realpath "$here/../..")"
for phase in baseline trial43 mgrdown43 trial44 mgrdown44 rollbackWithoutManager; do
  # BusyBox versions log either "url:/path" or "GET /path".
  awk -v path="/$phase" '
    $1 !~ /^198\.51\.100\.1:[0-9]+:$/ { next }
    $2 ~ /^url:/ || $2 == "GET" {
      requested[$1] = ($2 == "url:" path || ($2 == "GET" && $3 == path))
    }
    $2 ~ /^response:/ {
      if (requested[$1] && $2 == "response:200") ok = 1
      delete requested[$1]
    }
    END { exit !ok }
  ' wan.log
done
grep -am1 -F 'STAGE 4 ' boot.log
for r in c h; do
  test "$(grep -a "^ALIVE $r " boot.log | sort -u | wc -l)" = 1
done
test "$(grep -a '^ALIVE m ' boot.log | sort -u | wc -l)" = 4
