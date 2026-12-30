# Try the router and smart plug in QEMU

English · [简体中文](qemu_zh_CN.md)

Choose the [router](#bpi-r3) or [plug](#esp32-c3) on x86-64 Linux. Download each set into its own empty directory and run the commands there. Management ports listen on loopback only. No compilation or root access is required.

## BPI-R3

**[Installation video](../assets/demo/qemu-router.mp4)** · Download the [Rescue image](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-rescue.img.gz), [Linux package](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-linux.olup), [BPI-R3 emulator](https://github.com/openlepus/emulator/releases/download/v0.3.0/openlepus-emulator-v0.3.0-linux-x86_64.tar.gz) and [QEMU Rescue EFI](https://github.com/openlepus/emulator/releases/download/qemu-v0.0.1-rc.2/openlepus-qemu-rescue-v0.0.1-rc.2.tar.gz). Allow 2 GiB for the VM and install the [runtime libraries](testing.md#install-the-bpi-r3-emulator) and Chromium.

**1. Prepare the virtual disk once.** Extract the RC3 image to a regular file and replace its boot component with the emulator EFI. Repeating this overwrites the installation. Use the original image for physical cards.

```sh
set -e
umask 077
tar xzf openlepus-emulator-v0.3.0-linux-x86_64.tar.gz --strip-components=3 openlepus-emulator-v0.3.0/build/bpi-r3/qemu-system-aarch64
tar xzf openlepus-qemu-rescue-v0.0.1-rc.2.tar.gz
gzip -dc openlepus-v0.0.1-bpi-r3-rescue.img.gz >sd.img
dd if=rescue-qemu.efi of=sd.img bs=512 seek=24576 conv=notrunc status=none
truncate -s 256M sd.img
```

**2. Start Web Rescue.** Run in terminal A and wait for `listening` on the console.

```sh
./qemu-system-aarch64 \
  -machine mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=-:lan:-:-:- \
  -m 2048 -smp 4 -nodefaults -no-user-config -display none -serial stdio -monitor none \
  -nic none -drive if=sd,format=raw,file=sd.img \
  -netdev user,id=lan,restrict=on,hostfwd=tcp:127.0.0.1:19443-10.0.2.15:443
```

**3. Install in the browser.** In terminal B, launch Chromium with a temporary profile. Only this browser uses the two local mappings.

```sh
chromium --user-data-dir="$(mktemp -d)" --no-proxy-server \
  --host-resolver-rules="MAP rescue.local 127.0.0.1:19443, MAP router.local 127.0.0.1:20443" \
  https://rescue.local/en
```

Use a trusted computer. If prompted, compare the certificate fingerprint with the SHA-256 value in A. Stop on a mismatch. Choose `openlepus-v0.0.1-bpi-r3-linux.olup`, confirm the virtual disk write and select **Install and restart**. Keep the browser open.

**4. Open Linux.** Wait for `routing ready`, then press Ctrl+C in A. Linux uses a different subnet. Use this command in A now and on subsequent boots.

```sh
./qemu-system-aarch64 \
  -machine mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=-:lan:-:-:- \
  -m 2048 -smp 4 -nodefaults -no-user-config -display none -serial stdio -monitor none \
  -nic none -drive if=sd,format=raw,file=sd.img \
  -netdev user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:20443-10.42.0.1:443
```

Open [router.local](https://router.local/) in the same browser and check Linux’s own fingerprint. Press Ctrl+C in A to stop QEMU.

## ESP32-C3

**[Relay video](../assets/demo/qemu-plug.mp4)** · Download [Espressif QEMU](https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/qemu-riscv32-softmmu-esp_develop_9.2.2_20261109-x86_64-linux-gnu.tar.xz) and the [ESP32-C3 guest](https://github.com/openlepus/emulator/releases/download/plug-qemu-v0.0.1/openlepus-plug-qemu-esp32c3-v0.0.1.tar.gz). Extract both and start the virtual plug.

```sh
tar xJf qemu-riscv32-softmmu-esp_develop_9.2.2_20261109-x86_64-linux-gnu.tar.xz
tar xzf openlepus-plug-qemu-esp32c3-v0.0.1.tar.gz
./qemu/bin/qemu-system-riscv32 -machine esp32c3 -nographic \
  -nic user,model=open_eth,restrict=on,hostfwd=tcp:127.0.0.1:18184-:80 \
  -drive file=plug-c3.bin,if=mtd,format=raw,snapshot=on
```

At `MEM ready`, open [127.0.0.1:18184](http://127.0.0.1:18184/), choose **Cycle for 1 s** and watch the GPIO output. Press Ctrl+A, release, then X to exit and discard changes. The relay is simulated. Wi-Fi and metering require the [physical ESP32-C2](getting-started.md#experimental-esp32-c2-plug).
