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
fetch_source parser.zip https://download.mooncakes.io/user/justjavac/http_parser/0.1.0.zip 58a65c89c8c793ad7212ee48f3b7893c29da37816b019ff7f537ad883dfe6a83
fetch_source lwip.tar.gz https://codeload.github.com/lwip-tcpip/lwip/tar.gz/77dcd25a72509eb83f72b033d219b1d40cd8eb95 85a09ebe68c260d4876e800220588e5a0b624266c994cc25da978210c2813f14
fetch_source u-boot.tar.gz https://codeload.github.com/u-boot/u-boot/tar.gz/5508406582f6f7120dce0c4b3059819a41788db2 9af5655e09851ece729f4bcdf36ab0c3617dbbbd2ea9f54afa3e1b01b1d589d9
mkdir -p "$out"/{shared,lwip,u-boot,obj}
cp -r libs/model/{moon.mod,rescue} "$out/shared/"
tar -C "$out/u-boot" -xzf "$cache/u-boot.tar.gz" --strip-components=1
cc=(clang -target aarch64-windows-msvc -ffreestanding -fno-stack-protector -ffunction-sections -Oz
    -DMOONBIT_NATIVE_NO_SYS_HEADER -I "$home/include"
    -I"$build_dir/efi/usr/include/efi" -I"$build_dir/efi/usr/include/efi/aarch64")
"${cc[@]}" -c "$home/lib/runtime/runtime.c" -o "$out/obj/sdk.obj"
if [[ $target == media-test || $target == recovery ]]; then
  source tools/installer-efi.sh
fi
if [[ $target != media-test ]]; then
  cc+=(-DOPENLEPUS_RESCUE)
  cp -r apps/rescue/server "$out/"
  unzip -q "$cache/parser.zip" -d "$out/parser"
  if [[ $target == recovery ]]; then
    echo 'members = ["./server", "./parser", "./shared", "./installer", "./proton_rsa", "./proton_pki"]' > "$out/moon.work"
    sed -i '/^import {/a\  "openlepus/installer@0.0.1",' "$out/server/moon.mod"
    sed -i '/^import {/a\  "openlepus/installer",' "$out/server/moon.pkg"
    rm "$out/server/readonly.mbt"
    cp apps/rescue/upload/upload.mbt "$out/server/"
    cat apps/rescue/upload/host.c >> "$out/server/host.c"
    moon build apps/dashboard/recovery --target-dir "$build_dir" --target wasm-gc --release --deny-warn
    export OPENLEPUS_RECOVERY_UI=1
  else
    unset OPENLEPUS_RECOVERY_UI
    echo 'members = ["./server", "./parser", "./shared"]' > "$out/moon.work"
  fi
  moon build apps/dashboard/diagnostics --target-dir "$build_dir" --target wasm-gc --release --deny-warn
  moon run apps/manager/rescue_pages --target-dir "$build_dir" --target native > "$out/server/pages.mbt"
  moon -C "$out" build --target-dir "$out/target" server --target native --release --deny-warn
  build=$out/target/native/release/build/openlepus/firmware
  printf 'GET /en HTTP/1.1\r\nHost: lab\r\n\r\n' | "$build/firmware.exe" > "$out/response"
  grep -Fq 'No system disk detected' "$out/response"
  tar -C "$out/lwip" -xzf "$cache/lwip.tar.gz" --strip-components=1
  for src in "$build/firmware.c" platform/efi/rescue/{runtime,bytes,media}.c; do
    "${cc[@]}" -c "$src" -o "$out/obj/$(basename "$src" .c).obj"
  done
  lwip=$out/lwip/src
  for src in platform/efi/rescue/network.c "$lwip"/core/{init,def,inet_chksum,ip,mem,memp,netif,pbuf,stats,sys,tcp,tcp_in,tcp_out,timeouts}.c \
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
mv u-boot.bin "$build_dir/$target.bin"
