#!/usr/bin/env bash
# Build the protocol probe independently of the Linux/Wasm workspace.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/lib/build-dir.sh
home=${MOON_HOME:-$HOME/.moon}
firmware=${1:?pass the EDK II ARM64 firmware path}
[[ -r $firmware ]]
tools/efi-headers.sh
out=$(mktemp -d "$build_dir/http.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
cp -r tests/http-probe "$out/probe"
mkdir -p "$build_dir/rescue-cache"
tools/lib/download.sh "$build_dir/rescue-cache/parser.zip" \
  58a65c89c8c793ad7212ee48f3b7893c29da37816b019ff7f537ad883dfe6a83 \
  https://download.mooncakes.io/user/justjavac/http_parser/0.1.0.zip
unzip -q "$build_dir/rescue-cache/parser.zip" -d "$out/parser"
echo 'members = ["./probe", "./parser"]' > "$out/moon.work"
moon -C "$out" fmt --check probe
moon -C "$out" build --target-dir "$out/target" probe --release --target native --deny-warn
build=$out/target/native/release/build/openlepus/http_probe
"$build/http_probe.exe"
cc=(clang -target aarch64-windows-msvc -ffreestanding -fno-stack-protector -ffunction-sections -Oz
    -DMOONBIT_NATIVE_NO_SYS_HEADER -I "$home/include" -I"$build_dir/efi/usr/include/efi" -I"$build_dir/efi/usr/include/efi/aarch64")
"${cc[@]}" -c "$home/lib/runtime/runtime.c" -o "$out/sdk.obj"
"${cc[@]}" -c "$build/http_probe.c" -o "$out/probe.obj"
for src in runtime bytes; do
  "${cc[@]}" -c "platform/efi/rescue/$src.c" -o "$out/$src.obj"
done
lld-link /nodefaultlib /entry:efi_main /subsystem:efi_application /opt:ref /out:"$out/probe.efi" "$out"/*.obj
stat -c 'HTTP probe EFI size %s bytes' "$out/probe.efi"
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
