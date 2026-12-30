#!/usr/bin/env bash
set -euo pipefail
umask 077
bash .github/ci/ubuntu-apt.sh add board-lab
# Extract the mDNS client without installing or starting a host service.
mkdir "$RUNNER_TEMP/mdns"
(
  cd "$RUNNER_TEMP/mdns"
  apt-get download libnss-mdns avahi-daemon libavahi-core7 libavahi-common3 libdaemon0
  for package in *.deb; do dpkg-deb -x "$package" .; done
)
moon run tools/showcase.mbtx -- prepare
moon run tools/showcase.mbtx -- qemu
moon run tools/showcase.mbtx -- factory-check
moon -C tests/e2e/browser build compact --target js --deny-warn
# Only the disposable network and mount namespaces see this resolver.
# The browser, emulator and MoonBit client run as the runner user.
parent=$(readlink /proc/self/ns/net)
for scenario in exercise fault retry fallback; do
  locale=en
  if [[ "$scenario" == retry ]]; then locale=zh-CN; fi
  sudo unshare --mount --net --fork --kill-child bash .github/ci/board-lab.sh \
    "$(id -u)" "$(id -g)" "$HOME" "$PATH" "$MOON_HOME" "$OPENLEPUS_BUILD_DIR" \
    "$parent" "$RUNNER_TEMP/mdns" "$scenario" "$locale"
done
