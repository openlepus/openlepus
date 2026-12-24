#!/bin/sh
set -eu
case "${1:-}" in
  bound)
    case "$ip" in 10.42.0.1[0-4][0-9]|10.42.0.150) ;; *) exit 1 ;; esac
    test "$subnet" = 255.255.255.0
    test "$router" = 10.42.0.1
    test "$dns" = "$router"
    test "$lease" -gt 0
    echo 'DHCP reference accepted'
    exit 0 ;;
  deconfig) exit 0 ;;
esac
test "$$" = 1
/bin/busybox mount -t proc proc /proc
/bin/busybox ip link set eth0 up
/bin/busybox udhcpc -f -n -q -i eth0 -s /init -t 5 -T 2
exec /bin/busybox sleep 30
