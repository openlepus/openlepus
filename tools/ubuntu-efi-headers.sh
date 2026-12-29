#!/usr/bin/env bash
# Share the package-manager output across the EFI profiles of one build.
set -euo pipefail
source "$(dirname "$0")/versions.sh"
root=$1
mkdir -p "$root"
marker="$root/.gnu-efi-from-ubuntu-$UBUNTU_VERSION-apt"
(
  flock 9
  if [[ ! -e "$marker" ]]; then
    bash tools/ubuntu-packages.sh efi "$root"
    touch "$marker"
  fi
) 9>"$root/.gnu-efi-lock"
