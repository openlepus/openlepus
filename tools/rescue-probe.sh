#!/usr/bin/env bash
# Build the protocol probe independently of the Linux/Wasm workspace.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
home=${MOON_HOME:-$HOME/.moon}
firmware=${1:?pass the EDK II ARM64 firmware path}
[[ -r $firmware ]]
protocol=${2:-http}
case "$protocol" in
  http|dns) ;;
  *) echo "Expected http or dns" >&2; exit 2 ;;
esac
tools/efi-headers.sh
out=$(mktemp -d "$build_dir/$protocol.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
if [[ $protocol == dns ]]; then
  pkg=dns-probe
  cp -r tests/dns-probe "$out/$pkg"
  mkdir -p "$out/shared/service"
  cp libs/model/moon.mod "$out/shared/"
  cp -r libs/model/service/dns "$out/shared/service/"
  # Compile the host test vectors into this probe only.
  cp libs/model/service/dns/firmware_test.mbt "$out/$pkg/cases.mbt"
  echo 'members = ["./dns-probe", "./shared"]' > "$out/moon.work"
else
  pkg=probe
  cp -r tests/http-probe "$out/$pkg"
  echo 'members = ["./probe", "./parser"]' > "$out/moon.work"
fi
moon run tools/efi-library.mbtx -- "$out" "$pkg" "$out/probe.obj"
cc=(clang -target aarch64-windows-msvc -ffreestanding -fno-stack-protector -ffunction-sections -Oz
    -DMOONBIT_NATIVE_NO_SYS_HEADER -I "$home/include" -I"$build_dir/efi/usr/include/efi" -I"$build_dir/efi/usr/include/efi/aarch64")
"${cc[@]}" -c "$home/lib/runtime/runtime.c" -o "$out/sdk.obj"
for src in runtime bytes; do
  "${cc[@]}" -c "platform/efi/rescue/$src.c" -o "$out/$src.obj"
done
lld-link /nodefaultlib /entry:efi_main /subsystem:efi_application /opt:ref /out:"$out/probe.efi" "$out"/*.obj
stat -c "${protocol^^} probe EFI size %s bytes" "$out/probe.efi"
disk=$out/esp.img
truncate -s 16M "$disk"
mformat -i "$disk" ::
mmd -i "$disk" ::EFI ::EFI/BOOT
mcopy -i "$disk" "$out/probe.efi" ::EFI/BOOT/BOOTAA64.EFI
timeout 90 qemu-system-aarch64 -machine virt,acpi=off -cpu cortex-a57 -accel tcg -m 512 \
  -nodefaults -display none -serial stdio -monitor none -bios "$firmware" \
  -drive "if=none,id=esp,file=$disk,format=raw,readonly=on" -device virtio-blk-device,drive=esp \
  -device virtio-rng-device -no-reboot | tr -d '\r' | tee "$out/serial.log"
grep -Fxq 'PROBE PASS' "$out/serial.log"
