#!/usr/bin/env bash
# Rebuild the isolated virt firmware from pinned sources. Never access a host disk device.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
root=$PWD
target=rescue
case ${1:-} in
  --direct) target=direct ;;
  --recovery) target=recovery; umask 077 ;;
  --media-test) target=media-test; umask 077 ;;
  "") ;;
  *) exit 2 ;;
esac
probe=${OPENLEPUS_RESCUE_PROBE:-0}
dhcp=${OPENLEPUS_RESCUE_DHCP:-0}
dns=${OPENLEPUS_RESCUE_DNS:-0}
metrics=${OPENLEPUS_RESCUE_METRICS:-0}
case "$dhcp" in
  0) ;;
  1)
    if [[ $target == media-test || $probe != 0 ]]; then
      echo "The isolated DHCP profile requires Web Rescue without the probe" >&2
      exit 2
    fi ;;
  *) echo "Expected 0 or 1 for OPENLEPUS_RESCUE_DHCP" >&2; exit 2 ;;
esac
case "$dns" in
  0) ;;
  1)
    if [[ $dhcp != 1 ]]; then
      echo "The local DNS profile requires OPENLEPUS_RESCUE_DHCP=1" >&2
      exit 2
    fi ;;
  *) echo "Expected 0 or 1 for OPENLEPUS_RESCUE_DNS" >&2; exit 2 ;;
esac
case "$probe:$metrics" in
  0:0) ;;
  1:0|0:1|1:1)
    if [[ $target == media-test ]]; then
      echo "Service probes and metrics require Web Rescue" >&2
      exit 2
    fi ;;
  *) echo "Expected 0 or 1 for OPENLEPUS_RESCUE_PROBE and OPENLEPUS_RESCUE_METRICS" >&2; exit 2 ;;
esac
image=$target
home=${MOON_HOME:-$HOME/.moon}
export CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}
tools/efi-headers.sh
cache=$build_dir/rescue-cache
mkdir -p "$cache"
out=$(mktemp -d "$build_dir/rescue-build.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
fetch_source() {
  tools/lib/download.sh "$cache/$1" "$3" "$2"
}
read -r uboot_digest uboot_url < tools/uboot.sha256
fetch_source u-boot.tar.gz "$uboot_url" "$uboot_digest"
mkdir -p "$out"/{shared,lwip,u-boot,obj}
cp -r libs/model/{moon.mod,rescue} "$out/shared/"
tar -C "$out/u-boot" -xzf "$cache/u-boot.tar.gz" --strip-components=1
cc=(clang -target aarch64-windows-msvc -ffreestanding -fno-stack-protector -ffunction-sections -Oz
    -DMOONBIT_NATIVE_NO_SYS_HEADER -I "$home/include"
    -I"$build_dir/efi/usr/include/efi" -I"$build_dir/efi/usr/include/efi/aarch64")
"${cc[@]}" -c "$home/lib/runtime/runtime.c" -o "$out/obj/sdk.obj"
if [[ $dns == 1 ]]; then
  # The installer also polls DNS during scans and uploads.
  cc+=(-DOPENLEPUS_RESCUE_DNS)
fi
if [[ $target == media-test || $target == recovery ]]; then
  source tools/installer-efi.sh
fi
if [[ $target != media-test ]]; then
  cc+=(-DOPENLEPUS_RESCUE)
  fetch_source lwip.tar.gz https://codeload.github.com/lwip-tcpip/lwip/tar.gz/77dcd25a72509eb83f72b033d219b1d40cd8eb95 85a09ebe68c260d4876e800220588e5a0b624266c994cc25da978210c2813f14
  cp -r apps/rescue/server "$out/"
  # Keep optional services and counters out of normal firmware. Measure file
  # sizes without counters and compare runtime peaks with counters in both.
  extra=()
  if [[ $probe == 1 ]]; then
    image+=-probe
    cc+=(-DOPENLEPUS_RESCUE_PROBE)
    extra+=(platform/efi/rescue/probe.c "$out/lwip/src/core/udp.c")
    mkdir -p "$out/shared/service"
    cp -r libs/model/service/probe "$out/shared/service/"
    sed -i '/^import {/a\  "openlepus/model/service/probe",' "$out/server/moon.pkg"
  else
    rm "$out/server/probe.mbt"
  fi
  if [[ $dhcp == 1 ]]; then
    image+=-dhcp
    cc+=(-DOPENLEPUS_RESCUE_DHCP)
    mkdir -p "$out/shared/service"
    cp -r libs/model/service/dhcp "$out/shared/service/"
    sed -i '/^import {/a\  "openlepus/model/service/dhcp",' "$out/server/moon.pkg"
  else
    rm "$out/server/dhcp.mbt"
  fi
  if [[ $dns == 1 ]]; then
    image+=-dns
    extra+=(platform/efi/rescue/dns.c "$out/lwip/src/core/udp.c")
    cp -r libs/model/service/dns "$out/shared/service/"
    sed -i '/^import {/a\  "openlepus/model/service/dns",' "$out/server/moon.pkg"
  else
    rm "$out/server/dns.mbt"
  fi
  if [[ $metrics == 1 ]]; then
    image+=-metrics
    cc+=(-DOPENLEPUS_RESCUE_METRICS)
    extra+=(platform/efi/rescue/metrics.c)
  fi
  if [[ $target == recovery ]]; then
    echo 'members = ["./server", "./parser", "./shared", "./installer", "./proton_rsa", "./proton_pki"]' > "$out/moon.work"
    sed -i '/^import {/a\  "openlepus/installer@0.0.1",' "$out/server/moon.mod"
    sed -i '/^import {/a\  "openlepus/installer",' "$out/server/moon.pkg"
    rm "$out/server/readonly.mbt"
    cp apps/rescue/upload/upload.mbt "$out/server/"
    moon build apps/dashboard/recovery --target-dir "$build_dir" --release --deny-warn
    export OPENLEPUS_RECOVERY_UI=1
  else
    unset OPENLEPUS_RECOVERY_UI
    echo 'members = ["./server", "./parser", "./shared"]' > "$out/moon.work"
  fi
  moon build apps/dashboard/diagnostics --target-dir "$build_dir" --release --deny-warn
  moon run apps/manager/rescue_pages --target-dir "$build_dir" > "$out/server/pages.mbt"
  moon run tools/efi-library.mbtx -- "$out" server "$out/obj/firmware.obj"
  tar -C "$out/lwip" -xzf "$cache/lwip.tar.gz" --strip-components=1
  for src in platform/efi/rescue/{runtime,bytes,media}.c; do
    "${cc[@]}" -c "$src" -o "$out/obj/$(basename "$src" .c).obj"
  done
  lwip=$out/lwip/src
  for src in platform/efi/rescue/network.c "${extra[@]}" \
    "$lwip"/core/{init,def,inet_chksum,ip,mem,memp,netif,pbuf,stats,sys,tcp,tcp_in,tcp_out,timeouts}.c \
    "$lwip"/core/ipv4/{etharp,ip4,ip4_addr}.c "$lwip/netif/ethernet.c"; do
    "${cc[@]}" -Iplatform/efi/port -I"$lwip/include" -c "$src" -o "$out/obj/$(basename "$src" .c).obj"
  done
fi
patch -d "$out/u-boot" -p1 < platform/uboot/rescue.patch
cd "$out/u-boot"
lld-link /nodefaultlib /entry:efi_main /subsystem:efi_application /opt:ref /out:cmd/rescue-snp.efi "$out"/obj/*.obj
build=(make -s)
# Only the U-Boot C compiler uses this cache. The EFI payload, provisioning
# step, assembly that embeds the payload and final links run on every build.
if [[ -n ${OPENLEPUS_UBOOT_CCACHE:-} ]]; then
  export CCACHE_DIR=$OPENLEPUS_UBOOT_CCACHE CCACHE_BASEDIR=$PWD
  export CCACHE_COMPILERCHECK=content
  # Each build has a different temporary directory. Keep DWARF paths stable.
  build+=("CC=$root/tools/uboot-cc.sh" "KCFLAGS=-fdebug-prefix-map=$PWD=.")
fi
"${build[@]}" qemu_arm64_defconfig
if [[ $target == direct || $target == recovery ]]; then
  # The default Mbed TLS path bypasses U-Boot's ARMv8 SHA-256 transform.
  # Keep the unrolled C implementation for CPUs without SHA2 instructions.
  patch -p1 --fuzz=0 < "$root/platform/uboot/sha256.patch"
  scripts/config --disable SHA256_SMALLER
  cp "$root/platform/uboot/olmedia.c" cmd/
  echo 'obj-y += olmedia.o' >> cmd/Makefile
  cat "$root/platform/uboot/ab.env" >> board/emulation/qemu-arm/qemu-arm.env
  scripts/config --enable CMD_HASH --enable HASH_VERIFY --set-str BOOTCOMMAND 'run ol_scan' --set-val BOOTDELAY 0
else
  scripts/config --set-str BOOTCOMMAND 'bootefi rescue' --set-val BOOTDELAY 0
fi
"${build[@]}" olddefconfig
"${build[@]}" -j"${JOBS:-4}"
stat -c '%n %s bytes' cmd/rescue-snp.efi u-boot.bin
if [[ $target != media-test ]]; then
  mv cmd/rescue-snp.efi "$build_dir/$image.efi"
fi
mv u-boot.bin "$build_dir/$image.bin"
