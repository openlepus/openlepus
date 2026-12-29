#!/usr/bin/env bash
# Run inside the Ubuntu image layer so the package indexes stay out of the image.
set -euo pipefail
list=$(bash /opt/ubuntu-host.sh "$1")
mapfile -t packages <<< "$list"
apt-get -o Acquire::Retries=3 update -qq
DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 install -y --no-install-recommends "${packages[@]}"
rm -rf /var/lib/apt/lists/*
