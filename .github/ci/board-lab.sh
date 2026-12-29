#!/usr/bin/env bash
# Run only through board-showcase.sh in a fresh network and mount namespace.
set -euo pipefail
runner_uid=$1 runner_gid=$2 runner_home=$3 runner_path=$4 moon_home=$5
build_dir=$6 parent=$7 mdns=$8 scenario=$9 locale=${10}
as_runner=(setpriv --reuid="$runner_uid" --regid="$runner_gid" --clear-groups)
[[ $(readlink /proc/self/ns/net) != "$parent" ]]
mount -t tmpfs tmpfs /run
install -d -o "$runner_uid" -g "$runner_gid" /run/avahi-daemon
# Avahi checks the owner of its socket directory by account name.
# Map it to the unprivileged runner only in this private mount namespace.
sed "/^avahi:/d" /etc/passwd > /run/passwd
echo "avahi:x:$runner_uid:$runner_gid:mDNS client:/run/avahi-daemon:/usr/sbin/nologin" >> /run/passwd
sed "/^avahi:/d" /etc/group > /run/group
echo "avahi:x:$runner_gid:" >> /run/group
# sudo can inherit the private build umask. Only the resolver
# configuration and account maps are public inside the lab.
chmod 0644 /run/passwd /run/group
mount --bind /run/passwd /etc/passwd
mount --bind /run/group /etc/group
printf "[server]\nuse-ipv6=no\nenable-dbus=no\nallow-interfaces=lab0\n[publish]\ndisable-publishing=yes\n" >/run/avahi.conf
sed "s/^hosts:.*/hosts: files mdns4/" /etc/nsswitch.conf > /run/nsswitch.conf
chmod 0644 /run/avahi.conf /run/nsswitch.conf
mount --bind /run/nsswitch.conf /etc/nsswitch.conf
libs="$mdns/usr/lib/x86_64-linux-gnu"
"${as_runner[@]}" env LD_LIBRARY_PATH="$libs" \
  "$mdns/usr/sbin/avahi-daemon" --no-drop-root --no-chroot --no-rlimits -f /run/avahi.conf >/run/mdns.log 2>&1 &
resolver=$!
trap "kill $resolver || true" EXIT
for i in {1..50}; do
  kill -0 "$resolver" || { head -1 /run/mdns.log; exit 1; }
  if test -S /run/avahi-daemon/socket; then break; fi
  sleep 0.1
done
test -S /run/avahi-daemon/socket
"${as_runner[@]}" --inh-caps=+net_admin,+net_raw --ambient-caps=+net_admin,+net_raw \
  env LD_LIBRARY_PATH="$libs" HOME="$runner_home" PATH="$runner_path" MOON_HOME="$moon_home" \
  OPENLEPUS_BUILD_DIR="$build_dir" OPENLEPUS_PARENT_NET="$parent" \
  OPENLEPUS_LOCALE="$locale" moon run tools/showcase.mbtx -- "$scenario"
