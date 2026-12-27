#!/bin/sh
# PID 1 and udhcpc hook for the independent wired ARM64 client.
set -eu
b=/bin/busybox
case "${1:-}" in
  bound)
    test "$subnet" = 255.255.255.0
    case "$ip" in
      10.0.2.3[2-5])
        test -z "${router:-}${dns:-}"
        test "$lease" = 60
        echo "Rescue DHCP /24 lease=60 without route or DNS" ;;
      10.42.0.1[0-4][0-9]|10.42.0.150)
        test "$router" = 10.42.0.1
        test "$dns" = "$router"
        test "$lease" = 3600
        "$b" ip addr add "$ip/24" dev eth0
        "$b" nslookup -type=TXT ready.openlepus.test "$dns" | "$b" grep -q wired
        echo "Router DHCP /24 lease=3600 gateway and DNS verified" ;;
    esac
    exit 0 ;;
  deconfig) exit 0 ;;
esac
test "$$" = 1
"$b" mount -t proc proc /proc
"$b" ip link set eth0 up
"$b" udhcpc -f -n -q -i eth0 -s /init -t 30 -T 2
exec "$b" poweroff -f
