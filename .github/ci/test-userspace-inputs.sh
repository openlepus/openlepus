#!/usr/bin/env bash
# Exercise changes against an isolated index without altering the checkout.
set -euo pipefail
script=$PWD/.github/ci/userspace-inputs.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
git init --quiet "$root"
cd "$root"

check() {
  local path=$1 expected=$2 actual=none
  local -a before after
  mapfile -t before < <(bash "$script")
  mkdir -p "$(dirname "$path")"
  printf 'changed\n' >> "$path"
  git add -- "$path"
  mapfile -t after < <(bash "$script")
  if [[ ${before[0]} != "${after[0]}" ]]; then actual=native; fi
  if [[ ${before[1]} != "${after[1]}" ]]; then
    if [[ $actual == native ]]; then actual=both; else actual=web; fi
  fi
  if [[ $expected != "$actual" ]]; then
    echo "$path changed $actual, expected $expected" >&2
    exit 1
  fi
}

check apps/dashboard/main.mbt web
check apps/dashboard/locale.mbt web
check tests/e2e/package-lock.json web
check tools/setup/install-web.sh web
check apps/manager/internal/scripts/compile.mbt both
check apps/manager/build_pages/main.mbt web
check apps/dashboard/components/warning.mbt web
check platform/linux/initramfs.list web
check services/linux/roles/roles.c native
check apps/network/main.mbt native
check apps/manager/internal/artifacts/paths.mbt both
check libs/model/ipv4.mbt both
check apps/dashboard/moon.mod both
check moon.work both
check tools/setup/install-moonbit.sh both
check tools/setup/versions.sh both
check tools/arm64/driver.mbtx both
check tools/arm64/size.mbtx none
check apps/rescue/server/main.mbt none
check platform/efi/rescue/network.c none
check docs/development.md none
