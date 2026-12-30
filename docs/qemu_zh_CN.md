# 用 QEMU 体验路由器和智能插座

[English](qemu.md) · 简体中文

在 x86-64 Linux 上选择[路由器](#bpi-r3)或[插座](#esp32-c3)。将对应附件下载到各自的空目录，在该目录运行命令。管理端口只绑定本机。无需编译或管理员权限。

## BPI-R3

**[安装录屏](../assets/demo/qemu-router.mp4)** · 下载 [Rescue 启动镜像](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-rescue.img.gz)、[Linux 安装包](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-linux.olup)、[BPI-R3 模拟器](https://github.com/openlepus/emulator/releases/download/v0.3.0/openlepus-emulator-v0.3.0-linux-x86_64.tar.gz) 和 [QEMU Rescue EFI](https://github.com/openlepus/emulator/releases/download/qemu-v0.0.1-rc.2/openlepus-qemu-rescue-v0.0.1-rc.2.tar.gz)。需要 2 GiB 虚拟机内存、[运行库](testing.md#install-the-bpi-r3-emulator)和 Chromium。

**1. 准备虚拟磁盘。** 只运行一次。以下命令将 RC3 镜像解压到普通文件，用模拟器专用 EFI 替换启动组件。重复执行会覆盖安装结果。真机写卡用原始镜像。

```sh
set -e
umask 077
tar xzf openlepus-emulator-v0.3.0-linux-x86_64.tar.gz --strip-components=3 openlepus-emulator-v0.3.0/build/bpi-r3/qemu-system-aarch64
tar xzf openlepus-qemu-rescue-v0.0.1-rc.2.tar.gz
gzip -dc openlepus-v0.0.1-bpi-r3-rescue.img.gz >sd.img
dd if=rescue-qemu.efi of=sd.img bs=512 seek=24576 conv=notrunc status=none
truncate -s 256M sd.img
```

**2. 启动 Web Rescue。** 在终端 A 运行，等待串口出现 `listening`。

```sh
./qemu-system-aarch64 \
  -machine mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=-:lan:-:-:- \
  -m 2048 -smp 4 -nodefaults -no-user-config -display none -serial stdio -monitor none \
  -nic none -drive if=sd,format=raw,file=sd.img \
  -netdev user,id=lan,restrict=on,hostfwd=tcp:127.0.0.1:19443-10.0.2.15:443
```

**3. 用浏览器安装。** 终端 B 打开独立 Chromium 窗口。域名映射只对这个窗口生效。

```sh
chromium --user-data-dir="$(mktemp -d)" --no-proxy-server \
  --host-resolver-rules="MAP rescue.local 127.0.0.1:19443, MAP router.local 127.0.0.1:20443" \
  https://rescue.local/en
```

仅在可信电脑上继续。遇到证书警告时，对照终端 A 的 SHA-256 指纹，不匹配就停止。选择 `openlepus-v0.0.1-bpi-r3-linux.olup`，确认写入虚拟磁盘，点击 **Install and restart**。保留浏览器窗口。

**4. 进入 Linux。** 等待 `routing ready`，在终端 A 按 Ctrl+C。Linux 使用不同的网段，改用以下命令启动，后续也只需这条命令。

```sh
./qemu-system-aarch64 \
  -machine mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=-:lan:-:-:- \
  -m 2048 -smp 4 -nodefaults -no-user-config -display none -serial stdio -monitor none \
  -nic none -drive if=sd,format=raw,file=sd.img \
  -netdev user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:20443-10.42.0.1:443
```

在同一浏览器打开 [router.local](https://router.local/)，核对 Linux 自己的证书指纹。按 Ctrl+C 退出虚拟机。

## ESP32-C3

**[开关录屏](../assets/demo/qemu-plug.mp4)** · 下载 [乐鑫 QEMU](https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/qemu-riscv32-softmmu-esp_develop_9.2.2_20261109-x86_64-linux-gnu.tar.xz) 和 [ESP32-C3 虚拟机包](https://github.com/openlepus/emulator/releases/download/plug-qemu-v0.0.1/openlepus-plug-qemu-esp32c3-v0.0.1.tar.gz)，解压并启动虚拟插座。

```sh
tar xJf qemu-riscv32-softmmu-esp_develop_9.2.2_20261109-x86_64-linux-gnu.tar.xz
tar xzf openlepus-plug-qemu-esp32c3-v0.0.1.tar.gz
./qemu/bin/qemu-system-riscv32 -machine esp32c3 -nographic \
  -nic user,model=open_eth,restrict=on,hostfwd=tcp:127.0.0.1:18184-:80 \
  -drive file=plug-c3.bin,if=mtd,format=raw,snapshot=on
```

看到 `MEM ready` 后打开 [127.0.0.1:18184](http://127.0.0.1:18184/)，点击 **Cycle for 1 s**，观察终端里的 GPIO 变化。按 Ctrl+A，松开后按 X 退出，修改不保留。继电器是模拟的，ESP32-C2 的 Wi-Fi 和计量需在[真机](getting-started_zh_CN.md#实验性-esp32-c2-插座)上体验。
