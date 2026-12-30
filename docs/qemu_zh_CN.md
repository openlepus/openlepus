# 用 QEMU 体验路由器和智能插座

[English](qemu.md) · 简体中文

两台虚拟机相互独立。在 Linux x86-64 上选择一条路径即可。只在可信电脑上使用本机回环端口，管理页面没有登录保护。无需真实设备、root 权限或编译源码。

- [BPI-R3 路由器](#bpi-r3) · [观看录屏](../assets/demo/qemu-router.mp4)
- [ESP32-C3 智能插座](#esp32-c3) · [观看录屏](../assets/demo/qemu-plug.mp4)

## BPI-R3

需要 Bash、curl、OpenSSL、GNU coreutils、gzip、tar 和两个终端。请核对[模拟器依赖库](testing.md#install-the-bpi-r3-emulator)。浏览器安装还需要 Chromium 和第三个终端。虚拟机使用 2 GiB 内存，本机回环端口 19443 和 20443 需要空闲。

请配套使用以下三个发布包。

- [OpenLepus RC2](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.2) — Rescue 磁盘镜像和未签名的 Linux 安装包。
- [QEMU Rescue EFI](https://github.com/openlepus/emulator/releases/tag/qemu-v0.0.1-rc.2) — 虚拟机首次创建设备身份时使用不同的随机源。直接使用实板 EFI 会提示 board entropy unavailable。
- [OpenLepus Emulator v0.3.0](https://github.com/openlepus/emulator/releases/tag/v0.3.0) — 包含常规 QEMU 缺少的 mt7986-router 机型。

> 给 BPI-R3 真机写卡时，使用[原始 Rescue 镜像](getting-started_zh_CN.md#bpi-r3-安装与修复)。下方命令用 `rescue-qemu.efi` 替换了启动组件，生成的 `sd.img` 仅适用于 QEMU。请使用全新的私有目录，启动后的磁盘包含设备私钥，不要分享。管理页没有登录保护，请仅在可信电脑上使用以下受限回环端口转发。

### 1. 准备虚拟磁盘

在终端 A 执行一次，出现错误就停止。以下偏移量和摘要仅适用于这组 RC2 文件。最后一步将虚拟磁盘补齐到 QEMU 要求的 2 的整数次幂大小，保留两份 GPT 的原位置。

```sh
set -eu
umask 077
mkdir rc2-lab
cd rc2-lab
router=https://github.com/openlepus/openlepus/releases/download
emulator=https://github.com/openlepus/emulator/releases/download
emu=openlepus-emulator-v0.3.0-linux-x86_64.tar.gz
efi=openlepus-qemu-rescue-v0.0.1-rc.2.tar.gz
curl -qfsSLO "$emulator/v0.3.0/$emu"
curl -qfsSLO "$emulator/qemu-v0.0.1-rc.2/$efi"
for file in SHA256SUMS openlepus-v0.0.1-bpi-r3-rescue.img.gz openlepus-v0.0.1-bpi-r3-linux.olup
do
  curl -qfsSLO "$router/v0.0.1-rc.2/$file"
done
sha256sum -c <<EOF
99bc74379fb1c5fa90ee0d28018ae277bc5b729347fd157ae364e9aecf2076ff  $emu
88cfeba19bc7a18135e750287800033800e49c806b8273f46a7586d2d72d3cea  $efi
6dde510f2d047db4dbad8bebaad5d27b786a8c9e9d4a8040cde9b61ef5229d27  SHA256SUMS
EOF
grep 'bpi-r3-' SHA256SUMS | sha256sum -c
tar xzf "$emu" --strip-components=3 openlepus-emulator-v0.3.0/build/bpi-r3/qemu-system-aarch64
tar xzf "$efi"
gzip -dc openlepus-v0.0.1-bpi-r3-rescue.img.gz >sd.img
dd if=rescue-qemu.efi of=sd.img bs=512 seek=24576 conv=notrunc status=none
echo '6cdfab62d24e2ca0cf71a02cabe8d8839061b64fc813d170158458299347ce9c  sd.img' | sha256sum -c
truncate -s 256M sd.img
```

### 2. 启动 Rescue 并安装 Linux

在终端 A 运行下列命令，等到出现 Rescue 证书指纹和监听地址。

```sh
./qemu-system-aarch64 \
  -machine mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=-:lan:-:-:- \
  -m 2048 -smp 4 -nodefaults -no-user-config -display none -serial stdio -monitor none \
  -nic none -drive if=sd,format=raw,file=sd.img \
  -netdev user,id=lan,restrict=on,hostfwd=tcp:127.0.0.1:19443-10.0.2.15:443
```

在终端 B 从上一级目录进入工作目录。对照终端 A 的 Rescue 输出核对 SHA-256 指纹，忽略冒号和大小写。不一致就停止。

```sh
cd rc2-lab
openssl s_client -connect 127.0.0.1:19443 -servername rescue.local </dev/null 2>/dev/null |
  openssl x509 >rescue.pem
openssl x509 -in rescue.pem -noout -fingerprint -sha256
```

**浏览器安装。** 核对指纹后，在第三个终端用独立配置启动 Chromium。命令只为这个浏览器进程映射两个域名，无需修改系统 DNS 或 hosts 文件。请按本机安装情况替换 `chromium` 命令。

```sh
chromium --user-data-dir="$(mktemp -d)" --no-proxy-server \
  --host-resolver-rules="MAP rescue.local 127.0.0.1:19443, MAP router.local 127.0.0.1:20443" \
  https://rescue.local/en
```

浏览器会提示证书不受信任。只在确认连接到本次虚拟机且证书指纹一致后继续。首次启动显示 **Incomplete installation** 属于正常现象。在 Web Rescue 中选择 `openlepus-v0.0.1-bpi-r3-linux.olup`，核对 BPI-R3 和 SD 目标，勾选写入确认，选择 **Install and restart**。保留这个浏览器窗口。等终端 A 显示 `startup https` 和 `routing ready`，直接进入第 3 步。此时 Linux 使用的转发端口尚未启用，页面可能仍在等待。

**命令行安装（与浏览器安装二选一）。** 以下命令会确认写入虚拟磁盘。核对指纹后在终端 B 执行，应依次看到 received、verified 和 installed。重启期间保持终端 A 运行，等 Linux 输出 startup https 和 routing ready。

```sh
curl -qfsS --noproxy '*' --cacert rescue.pem --connect-to rescue.local:443:127.0.0.1:19443 \
  -H 'Origin: https://rescue.local' \
  -H 'Content-Type: application/octet-stream' \
  -H 'X-OpenLepus-Confirm: write-and-restart' \
  -H 'Expect:' \
  --data-binary @openlepus-v0.0.1-bpi-r3-linux.olup --max-time 230 https://rescue.local:443/install
```

### 3. 访问已安装的路由器

Linux 的 LAN 网段不同。启动完成后，在终端 A 按 Ctrl+C 停止 QEMU，在同一目录中执行下列命令。以后直接用这条命令启动，重新制作磁盘会丢失安装结果。

```sh
./qemu-system-aarch64 \
  -machine mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=-:lan:-:-:- \
  -m 2048 -smp 4 -nodefaults -no-user-config -display none -serial stdio -monitor none \
  -nic none -drive if=sd,format=raw,file=sd.img \
  -netdev user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:20443-10.42.0.1:443
```

在终端 B 读取独立的 Linux 证书指纹，与终端 A 的 Wired device 输出核对，不一致就停止。

```sh
openssl s_client -connect 127.0.0.1:20443 -servername router.local </dev/null 2>/dev/null |
  openssl x509 >router.pem
openssl x509 -in router.pem -noout -fingerprint -sha256
```

在刚才的 Chromium 窗口中打开 [Linux 管理页](https://router.local/)，核对新的证书指纹后再继续。若只用命令行安装，可运行上面的 Chromium 命令，将末尾的网址换成 `https://router.local/`。也可以在终端 B 检查 HTTP 状态码是否为 200。

```sh
curl -qfsS --noproxy '*' --cacert router.pem --connect-to router.local:443:127.0.0.1:20443 -o /dev/null -w '%{http_code}\n' https://router.local/
```

在终端 A 按 Ctrl+C 停止 QEMU。

## ESP32-C3

使用 [Espressif QEMU 9.2.2](https://github.com/espressif/qemu/releases/tag/esp-develop-9.2.2-20261109) 和[插座虚拟机包](https://github.com/openlepus/emulator/releases/tag/plug-qemu-v0.0.1)。电脑需要 Bash、curl、GNU coreutils、tar、xz、gzip 和空闲的本机端口 18184。以下命令在新目录中下载、校验并启动虚拟机。出错就停止。

**仅供模拟器使用。** 这份镜像在 ESP32-C3 上通过 OpenETH 运行 SETUP 管理页面。真机刷写请使用[ESP32-C2 应用包](getting-started_zh_CN.md#实验性-esp32-c2-插座)。模拟继电器可操作，无法验证 ESP32-C2 的真实 Wi-Fi、上网转发或电压计量。

```sh
set -eu
umask 077
mkdir plug-lab
cd plug-lab
emu=qemu-riscv32-softmmu-esp_develop_9.2.2_20261109-x86_64-linux-gnu.tar.xz
guest=openlepus-plug-qemu-esp32c3-v0.0.1.tar.gz
curl -qfsSLO "https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/$emu"
curl -qfsSLO "https://github.com/openlepus/emulator/releases/download/plug-qemu-v0.0.1/$guest"
sha256sum -c <<EOF_HASH
afa59465495295b8aa4f804768983fa30b0bbf33d0f68a047f9caa436b9164c0  $emu
bfefb78c0ab1d45693143439fcab9898278f19b349c95965e76b0098a6f9131a  $guest
EOF_HASH
tar xJf "$emu"
tar xzf "$guest"
./qemu/bin/qemu-system-riscv32 -machine esp32c3 -nographic \
  -nic user,model=open_eth,restrict=on,hostfwd=tcp:127.0.0.1:18184-:80 \
  -drive file=plug-c3.bin,if=mtd,format=raw,snapshot=on
```

等终端显示 `MEM ready`，在同一台电脑上打开 [http://127.0.0.1:18184/](http://127.0.0.1:18184/)。系统信息应显示 **ESP32-C3 · QEMU**。选择 **Cycle for 1 s**，观察终端先后输出 `GPIO 0` 和 `GPIO 1`，随后关闭模拟开关。可展开 DHCP 和 DNS 面板查看配置。按 Ctrl+A，松开后按 X 退出。磁盘使用快照，退出后不保留更改。再次运行时进入 `plug-lab`，只执行最后一条 QEMU 命令。
