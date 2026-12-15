#!/usr/bin/env bash
# Stage both archives before replacing a working lab or its credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
umask 077
mkdir -p "$build_dir/apk"
stage=$(mktemp -d "$build_dir/.lab.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/lab" "$stage/admin"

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
cat "$build_dir/pages/initramfs.list" platform/linux/lab.list > "$stage/lab.list"
archive "$stage/lab.list" "$stage/lab.cpio"

# The upstream and client use the peer archive, without the router identity.
admin="$stage/admin"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -days 2 -subj "/CN=OpenLepus Lab" -addext "subjectAltName=IP:127.0.0.1,IP:10.42.0.1" \
  -keyout "$admin/server.key" -out "$admin/server.crt"
openssl rand -out "$admin/password" -hex 24
openssl rand -out "$admin/wireless" -hex 16
hash=$(openssl passwd -6 -in "$admin/password")
printf 'admin:%s\n' "$hash" > "$admin/users"
cat "$stage/lab.list" platform/linux/admin.list platform/linux/device.list > "$admin/list"
archive "$admin/list" "$admin/router.cpio"

# Keep the previous set together if publishing any of the four names fails.
outputs=(lab lab.list lab.cpio admin)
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
