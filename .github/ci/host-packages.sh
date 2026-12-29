#!/usr/bin/env bash
set -euo pipefail
work="$RUNNER_TEMP/host-plan"
cache="$RUNNER_TEMP/host-debs"
apt=(bash .github/ci/ubuntu-apt.sh -o "Dir::Etc::sourceparts=$PWD/tools/apt")
if [[ $1 == plan ]]; then
  mkdir -p "$work"
  packages=()
  case "$PROFILE" in
    toolchain) ;;
    board)
      packages+=(libatomic1 libfdt1 libglib2.0-0t64 libslirp0 zlib1g device-tree-compiler
        gdisk e2fsprogs gzip cpio libarchive-tools squashfs-tools u-boot-tools) ;;
    guest)
      packages=(qemu-system-arm cpio libarchive-tools squashfs-tools)
      case "$SUITE" in
        smoke|network|native|services|first-https|all) packages+=(tcpdump) ;;
      esac
      case "$SUITE" in
        efi|all) packages+=(mtools fdisk qemu-efi-aarch64 unzip) ;;
        rescue) packages+=(qemu-efi-aarch64) ;;
        boot|media|media-*|install) packages+=(fdisk qemu-efi-aarch64) ;;
      esac
      case "$SUITE" in
        boot|media|media-*|install|all|rescue)
          packages+=(bison flex libssl-dev device-tree-compiler unzip) ;;
      esac
      ;;
    *) exit 1 ;;
  esac
  for tool in clang clang++ ld.lld llvm-{ar,nm,objcopy,objdump,readelf,strip,extract} llc; do
    if [[ $PROFILE == board || ! -x "/usr/lib/llvm-23/bin/$tool" ]]; then
      packages+=(clang-23 lld-23 llvm-23)
      break
    fi
  done
  if (( ! ${#packages[@]} )); then exit 0; fi
  printf '%s\n' "${packages[@]}" > "$work/packages"
  "${apt[@]}" update -qq
  # Resolve against signed metadata before restoring any bytes.
  "${apt[@]}" --print-uris -o Acquire::ForceHash=sha256 install -y --no-install-recommends "${packages[@]}" |
    awk '$2 ~ /^[a-zA-Z0-9+~._%:-]+\.deb$/ && $4 ~ /^SHA256:[a-f0-9]+$/ && length($4)==71 {print substr($4,8), $2}' |
    LC_ALL=C sort > "$work/manifest"
  if [[ -s "$work/manifest" ]]; then
    echo "digest=$(sha256sum "$work/manifest" | cut -d' ' -f1)" >> "$GITHUB_OUTPUT"
  fi
  exit 0
fi
[[ $1 == install ]]
[[ -s "$work/packages" ]] || exit 0
mapfile -t packages < "$work/packages"
# Never give root the restored directory. Stage only current files, and
# verify each copy before allowing APT to reuse it, even on exact hits.
archives="$work/archives"
mkdir -p "$archives/partial"
hits=0
while read -r sha name; do
  if [[ -f "$cache/$name" && ! -L "$cache/$name" ]] &&
     cp "$cache/$name" "$archives/$name" &&
     echo "$sha  $archives/$name" | sha256sum --check --status; then
    ((++hits))
  else
    rm -f "$archives/$name"
  fi
done < "$work/manifest"
echo "Host packages reused: $hits / $(wc -l < "$work/manifest")" | tee -a "$GITHUB_STEP_SUMMARY"
install_args=(-o "Dir::Cache::archives=$archives" install -y --no-install-recommends)
"${apt[@]}" --download-only "${install_args[@]}" "${packages[@]}"
# Save only the planned public archives, without any stale fallback files.
if [[ -e $cache || -L $cache ]]; then mv "$cache" "$work/old"; fi
mkdir "$cache"
while read -r sha name; do
  cp "$archives/$name" "$cache/$name"
done < "$work/manifest"
"${apt[@]}" "${install_args[@]}" "${packages[@]}"
