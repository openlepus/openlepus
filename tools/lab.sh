#!/usr/bin/env bash
# Stage both profiles before replacing any local archives or identities.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
umask 077
mkdir -p "$build_dir/apk"
stage=$(mktemp -d "$build_dir/.lab.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/lab" "$stage/admin" "$stage/wired"

base=https://dl-cdn.alpinelinux.org/alpine/v3.23/main/aarch64
while read -r digest name; do
  [[ $name =~ ^[a-zA-Z0-9_.+-]+\.apk$ ]] || {
    echo "Invalid lab package manifest" >&2
    exit 1
  }
  package="$build_dir/apk/$name"
  tools/lib/download.sh "$package" "$digest" "$base/$name"
  tar --warning=no-unknown-keyword -ixzf "$package" -C "$stage/lab" --no-same-owner
done < platform/linux/lab.sha256

# gen_init_cpio expands source paths after parsing each entry.
archive() {
  LAB_ROOT="$stage" "$build_dir/kernel/out/usr/gen_init_cpio" -t 0 -o "$2" "$1"
}
cat "$build_dir/pages/initramfs.list" platform/linux/{network,lab}.list > "$stage/lab.list"
archive "$stage/lab.list" "$stage/lab.cpio"

provision() {
  local dir=$1 name=$2 hash
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -days 2 -subj "/CN=OpenLepus $name" -addext "subjectAltName=IP:127.0.0.1,IP:10.42.0.1" \
    -keyout "$dir/server.key" -out "$dir/server.crt"
  openssl rand -out "$dir/password" -hex 24
  hash=$(openssl passwd -6 -in "$dir/password")
  printf 'admin:%s\n' "$hash" > "$dir/users"
}

# The upstream and client use the peer archive, without the router identity.
admin="$stage/admin"
provision "$admin" Lab
openssl rand -out "$admin/wireless" -hex 16
cat "$stage/lab.list" platform/linux/{admin,radio,device}.list > "$admin/list"
archive "$admin/list" "$admin/router.cpio"

# Only the disposable boot image receives the independent test identity.
wired="$stage/wired"
cat "$build_dir/pages/shared.list" platform/linux/{network,admin,wired}.list > "$wired/list"
archive "$wired/list" "$wired/router.cpio"
provision "$wired" Wired
archive platform/linux/wired-identity.list "$wired/identity.cpio"
cat "$wired/router.cpio" "$wired/identity.cpio" > "$wired/boot.cpio"

# Standalone candidate, appended only by the opt-in lab launcher.
for role in dhcp dns; do
  printf 'file /usr/sbin/lepus-%s ${OPENLEPUS_BUILD_DIR}/aarch64/lepus-%s 0755 0 0\n' "$role" "$role" > "$stage/$role.list"
  archive "$stage/$role.list" "$stage/$role.cpio"
done

# Keep the previous set together if publishing any of the names fails.
outputs=(lab lab.list lab.cpio admin wired dhcp.cpio dns.cpio)
rollback() {
  for item in "${outputs[@]}"; do
    if [[ ! -e $stage/$item ]]; then
      mv -T "$build_dir/$item" "$stage/$item"
    fi
    if [[ -e $stage/previous-$item || -L $stage/previous-$item ]]; then
      mv -T "$stage/previous-$item" "$build_dir/$item"
    fi
  done
  rm -rf -- "$stage"
}
trap rollback EXIT
for item in "${outputs[@]}"; do
  if [[ -e $build_dir/$item || -L $build_dir/$item ]]; then
    mv -T "$build_dir/$item" "$stage/previous-$item"
  fi
  mv -T "$stage/$item" "$build_dir/$item"
done
trap 'rm -rf -- "$stage"' EXIT
