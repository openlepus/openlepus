#!/usr/bin/env bash
# Share the package-manager output across the EFI profiles of one build.
set -euo pipefail
root=$1
mkdir -p "$root"
(
  flock 9
  if [[ ! -e "$root/.gnu-efi-from-apt" ]]; then
    bash tools/debian-packages.sh efi "$root"
    touch "$root/.gnu-efi-from-apt"
  fi
) 9>"$root/.gnu-efi-lock"
