# 在 QEMU 中通过 Chrome 安装 OpenLepus

[English](showcase.md) · 简体中文 · [查看操作动图](../assets/demo/rescue-zh-CN.gif)

QEMU 模拟 BPI-R3，从虚拟 TF 卡副本启动。UEFI 先提供 [Web Rescue](https://rescue.local)，安装完成后，当前标签页自动进入[路由管理页](https://router.local)。两个阶段都通过 DHCPv4 分配地址，通过 mDNS 解析本地名称。正式系统还提供常规 DNS。准备好依赖和镜像后，全程无需连接外网。

请保持有线网络隔离。任何能访问可写 Rescue 的客户端都可以确认写盘。Rescue 会验证安装包签名，并在写入每个数据块前校验其内容。

## 一次性准备

在 Linux 上以普通用户进入仓库根目录。按[工具链说明](development.md#toolchain)、[虚拟 TF 卡依赖](testing.md#boot-from-a-virtual-microsd-card)和[固件说明](firmware.md#reproduce-the-tests)准备环境。使用项目构建的 MT7986 QEMU。另需 OpenSSL、e2fsprogs、Google Chrome Stable、NSS certutil、iproute2、带 udhcpc 和 nslookup 的 BusyBox、util-linux 和 curl。必要时将 `OPENLEPUS_BUSYBOX` 设为 BusyBox 绝对路径。

在同一 Bash 会话执行，遇到错误就停下。已有配套 QEMU 构建目录时，导出其绝对路径到 `OPENLEPUS_BUILD_DIR`，跳过下面的构建。密钥、镜像和构建目录必须保密。严禁把 `qemu-only.img` 写入真机。

```sh
umask 077
mkdir -p .local
export OPENLEPUS_BUILD_DIR="$(mktemp -d "$PWD/.local/showcase.XXXXXXXX")"
unset OPENLEPUS_SERVICES OPENLEPUS_EFI OPENLEPUS_DIRECT_EFI
moon run tools/build.mbtx -- qemu bpi-r3
moon run tools/build.mbtx -- --jobs 6 kernel bpi-r3
moon run tools/build.mbtx -- --jobs 5 arm64 device
moon run tools/image.mbtx -- device --tf-local
moon run tools/firmware.mbtx -- rescue --efi-only
moon run tools/image.mbtx -- bpi-r3 --tf-local --rescue
moon run tools/showcase.mbtx -- prepare
moon run tools/showcase.mbtx -- qemu
```

## 核对自编译安装包

`prepare` 为本次实验生成独立的签名密钥和两张设备证书。Rescue 内置更新公钥和指定清单的摘要。上传时，设备自动验签，并在写入前逐块核对内容。自行编译无需项目的签名私钥。

在原构建环境中运行以下命令。第一步核对签名密钥与公钥是否配对，第二步验证清单签名，第三步逐字节比较待上传文件与本地构建产物。

```sh
p="$OPENLEPUS_BUILD_DIR/compact-install"
kit="$OPENLEPUS_BUILD_DIR/verification"
openssl pkey -in "$p/signing.pem" -pubout | cmp - "$kit/update.pub"
openssl dgst -sha256 -verify "$kit/update.pub" -signature "$p/sig" "$p/manifest"
cat "$p/sig" "$p/manifest" "$p/system" | cmp - "$kit/compact-1.olup"
```

两次 `cmp` 成功时没有输出，OpenSSL 应显示 `Verified OK`。任一步失败都应停止。重新运行 `prepare` 会生成新的密钥，旧 Rescue 会拒绝不匹配的安装包。请妥善保管私钥和个性化镜像。

核对网页身份时，分别对 `rescue.pem` 和 `router.pem` 使用以下命令，将结果与对应页面的服务器证书指纹比对。证书应来自可信构建目录。

```sh
for name in rescue router; do
  openssl x509 -in "$kit/$name.pem" -noout -fingerprint -sha256
done
```

## 为每次运行创建隔离网络

在 Bash 中定义以下函数。需要允许非特权用户创建用户和网络命名空间，可访问 `/dev/net/tun`，并已安装 systemd-resolved、对应服务账号、libnss_resolve，且 `/etc/systemd/resolved.conf` 为普通文件。人工操作需要本地 X11 显示，套接字在 `/tmp/.X11-unix`，如使用 Xauthority 文件，需放在 `/run` 之外。Ubuntu CI 使用 Avahi 的方式见[工作流](../.github/workflows/guest.yml)。

函数只在私有挂载和网络命名空间中配置解析服务。Chrome 在临时环境中信任本次构建的两张设备证书。请使用工具启动的浏览器，保留宿主机原有网络、DNS、证书和 hosts 配置。

```sh
showcase_lab() (
  set -eu
  export OPENLEPUS_PARENT_NET="$(readlink /proc/self/ns/net)"
  uid=$(id -u systemd-resolve)
  gid=$(id -g systemd-resolve)
  unset WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS
  unshare -Urm --propagation private sh -ec '
    mount -t tmpfs tmpfs /run
    mkdir -p /run/systemd/resolve
    printf "[Resolve]\nMulticastDNS=yes\nLLMNR=no\nDNSSEC=no\n" >/run/resolved.conf
    mount --bind /run/resolved.conf /etc/systemd/resolved.conf
    if test -d /etc/systemd/resolved.conf.d; then
      mount -t tmpfs tmpfs /etc/systemd/resolved.conf.d
    fi
    sed "s/^hosts:.*/hosts: files resolve/" /etc/nsswitch.conf >/run/nsswitch.conf
    mount --bind /run/nsswitch.conf /etc/nsswitch.conf
    exec unshare -Un --map-user="$1" --map-group="$2" --keep-caps sh -ec "$3" lab "$4"
  ' lab "$uid" "$gid" '
    /usr/lib/systemd/systemd-resolved &
    resolver=$!
    trap "kill $resolver || true" EXIT
    moon run tools/showcase.mbtx -- "$1"
  ' "$1"
)
```

## 人工安装

在同一终端执行 `OPENLEPUS_LOCALE=zh-CN showcase_lab manual`。含启动在内限时 15 分钟。直接执行 `showcase_lab manual` 可打开英文救援页。

1. 等待 Chrome 自动打开 `https://rescue.local`。确认 HTTPS 连接有效，启动固件为 UEFI，设备地址为 `10.0.2.15`。空白安装区首次显示“发现未完成的安装”属正常现象。
2. 点击文件选择框，在终端提示的构建目录下选择 `verification/compact-1.olup`。确认目标为 **BPI-R3 · SD**，版本为 **compact-1**。不一致时停止。
3. 勾选「我确认写入此磁盘并重启设备」，点击一次「安装并重启」。
4. 观察上传、写入和校验进度。重启时保持标签页打开，工具会自动更新客户端租约。等待浏览器自行进入 `https://router.local`。
5. 确认网络概览已实时更新，LAN 地址为 `10.42.0.1/24`。WAN 未连接符合预期。等终端确认有线 DNS 后关闭实验用 Chrome 窗口，工具会检查虚拟卡并停止 QEMU。

## Agent 自动验收

进入隔离网络前安装浏览器依赖。自动客户端会在 Chrome 中选择同一个包、确认写盘并检查管理页，无需显示器或人工确认。

```sh
bash tools/setup/install-web.sh
moon -C tests/e2e/browser build compact --target js --deny-warn
showcase_lab exercise
```

两条路径都要求命令退出码为零，且依次看到以下消息。记录提交版本、语言、最后成功的步骤及失败原因，禁止打印私有文件。

```text
rescue.local resolved on the wired link
router.local resolved on the wired link
Confirmed wired DNS after DHCP renewal
Verified installed payloads and confirmed boot
```

每次运行都会重新复制虚拟卡。隔离失败时检查命名空间和 TUN 权限。名称解析失败时检查租约和私有解析服务。遇到证书警告应停止并核对两张证书与镜像是否来自同一构建，禁止跳过 TLS 校验。重启后仍停留在救援页时，先检查新租约和第二个名称的解析结果。另见[中断恢复和回退测试](bpi-r3-hardware.md#browser-installation-on-a-personalized-compact-card)。

## 没有 DHCP 时能否发现设备

可以。在 [QEMU 实验](https://github.com/openlepus/openlepus/issues/558)中，固件使用固定的 IPv4 链路本地地址，Linux 客户端自动配置链路本地地址后成功访问了 `https://rescue.local`。安装完成后，测试脚本重新发起 DHCP 请求，客户端随后访问了 `https://router.local`。实验尚未验证桌面系统能否自行完成切换。本手册保留 DHCP。
