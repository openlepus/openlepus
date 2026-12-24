#!/bin/sh
set -eu
/bin/busybox ntpd -w -p 10.42.0.1 >/run/ntp-client.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true' EXIT
for i in $(/bin/busybox seq 1 15); do
  if /bin/busybox grep -q 'reply from 10\.42\.0\.1:.*strat:3' /run/ntp-client.log; then
    echo 'NTPTEST reference accepted'
    exit 0
  fi
  /bin/busybox sleep 1
done
exit 1
