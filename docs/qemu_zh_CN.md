# 在 QEMU 中运行 OpenLepus Router RC2

[English](qemu.md) · 简体中文

需要 Linux x86-64、两个终端、Bash、curl、OpenSSL、GNU coreutils、gzip 和 tar。虚拟机使用 2 GiB 内存，本机回环端口 19443 和 20443 需要空闲。无需开发板、root 权限或本地编译。

请配套使用以下三个发布包。

- [OpenLepus RC2](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.2) — Rescue 磁盘镜像和未签名的 Linux 安装包。
- [QEMU Rescue EFI](https://github.com/openlepus/emulator/releases/tag/qemu-v0.0.1-rc.2) — 虚拟机首次创建设备身份时使用不同的随机源。直接使用实板 EFI 会提示 board entropy unavailable。
- [OpenLepus Emulator v0.3.0](https://github.com/openlepus/emulator/releases/tag/v0.3.0) — 包含常规 QEMU 缺少的 mt7986-router 机型。

> 严禁将虚拟机 EFI 或虚拟磁盘写入真实硬件。请使用全新的私有目录，启动后的磁盘包含设备私钥，不要分享。管理页没有登录保护，请仅在可信电脑上使用以下受限回环端口转发。

## 1. 准备虚拟磁盘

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

## 2. 启动 Rescue 并安装 Linux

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

以下命令会确认写入虚拟磁盘。核对指纹后在终端 B 执行，应依次看到 received、verified 和 installed。重启期间保持终端 A 运行，等 Linux 输出 startup https 和 routing ready。

```sh
curl -qfsS --noproxy '*' --cacert rescue.pem --connect-to rescue.local:443:127.0.0.1:19443 \
  -H 'Origin: https://rescue.local' \
  -H 'Content-Type: application/octet-stream' \
  -H 'X-OpenLepus-Confirm: write-and-restart' \
  -H 'Expect:' \
  --data-binary @openlepus-v0.0.1-bpi-r3-linux.olup --max-time 230 https://rescue.local:443/install
```

## 3. 访问已安装的路由器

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

在终端 B 检查 HTTP 状态码是否为 200。如需浏览管理页面，在临时浏览器配置中打开[本机转发地址](https://127.0.0.1:20443/)。证书名称是 router.local，只有核对指纹一致后才可接受该地址的临时例外。不要全局关闭证书校验。

```sh
curl -qfsS --noproxy '*' --cacert router.pem --connect-to router.local:443:127.0.0.1:20443 -o /dev/null -w '%{http_code}\n' https://router.local/
```

在终端 A 按 Ctrl+C 停止 QEMU。若要演练 DHCP、mDNS 和完整浏览器流程，请使用[源码构建的隔离环境](showcase_zh_CN.md)。
