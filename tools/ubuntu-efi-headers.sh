#!/usr/bin/env bash
# Share the package-manager output across the EFI profiles of one build.
set -euo pipefail
root=$1
mkdir -p "$root"
(
  flock 9
  if [[ ! -e "$root/.gnu-efi-from-ubuntu-26.04-apt" ]]; then
    bash tools/ubuntu-packages.sh efi "$root"
    touch "$root/.gnu-efi-from-ubuntu-26.04-apt"
  fi
) 9>"$root/.gnu-efi-lock"
