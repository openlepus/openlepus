#!/usr/bin/env bash
# Emit cache inputs for the shared userspace and the requested kernel.
set -euo pipefail
source tools/setup/versions.sh

fingerprint() {
  local name=$1 digest
  digest=$(sha256sum)
  echo "$name=${digest%% *}"
}

packages=$(dpkg-query -W "${LLVM_PACKAGES[@]}" libc6)
echo "ubuntu=$UBUNTU_CACHE_TAG"
fingerprint digest <<< "$packages"
if [[ $1 == board ]]; then
  { echo "$packages"; dpkg-query -W device-tree-compiler; } | fingerprint board
fi

# Reject missing or reordered boundaries instead of reusing a partial key.
sections=$(awk '/^\/\/ CI: / { if (NF != 3) exit 1; print $3 }' tools/build.mbtx | paste -sd' ')
[[ "$sections" == 'qemu kernel arm64 filogic-kernel board shared tests' ]]
for target in kernel arm64 filogic-kernel; do
  awk -v target="$target" '/^\/\/ CI: / { section=$3 }
    !section || section=="shared" || section==target ||
    (target=="filogic-kernel" && section=="kernel")' tools/build.mbtx | fingerprint "$target"
done
