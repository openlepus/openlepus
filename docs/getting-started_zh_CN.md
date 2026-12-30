# 首次使用与恢复

[English](getting-started.md) · 简体中文

以下为两段真机录屏中的 Linux 命令，文件名按 RC3 发布附件更新。没有硬件可直接[运行 QEMU](qemu_zh_CN.md)。

请从 [RC3 发布附件](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.3) 获取同一版本的文件。[RC2](https://github.com/openlepus/openlepus/blob/3c6c4bfc00a6966b50899cdc02665ec295394a14/docs/getting-started_zh_CN.md) 和 [RC1 Live](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.1) 请使用对应版本的说明。

## BPI-R3 安装与修复

下载 [Rescue 启动镜像](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-rescue.img.gz) 和 [Linux 安装包](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-linux.olup)。解压镜像，保留 `.olup` 文件供网页安装。

```sh
gzip -dk openlepus-v0.0.1-bpi-r3-rescue.img.gz
lsblk -o NAME,TRAN,RM,SIZE,MOUNTPOINTS
```

**写卡会清除数据。** 保留原卡，使用至少有 491,520 个 512 字节扇区的备用卡。核对读卡器和容量，卸载卡上所有分区，将 `/dev/sdX` 换成整张卡的设备路径。

```sh
card=/dev/sdX
image=openlepus-v0.0.1-bpi-r3-rescue.img
sudo dd if="$image" of="$card" bs=4M oflag=direct conv=fsync status=progress &&
  sudo cmp -n "$(stat -c%s "$image")" "$image" "$card" && echo OK
```

看到 `OK` 后安全弹出。不要格式化、扩容或移动备用 GPT。BPI-R3 断电后记下原拨码，将 DC 12V 接口旁 **SW1 的 A、B、C、D 全部拨到高位**，再插卡。

![BPI-R3 的蓝色 SW1，四个白色拨杆均在高位](https://docs.banana-pi.org/picture/bpi-r3-jumper-all-high.png)

图片来自 [Banana Pi 官方入门指南](https://docs.banana-pi.org/en/BPI-R3/GettingStarted_BPI-R3)。

### 首次访问

1. 拔掉 WAN 和其他网线，只用 LAN 直连一台可信电脑，自动获取 IP 和 DNS。上电后打开 [Web Rescue](https://rescue.local/)。管理页面无需登录。
2. 上传同一版本的 `.olup`，核对 BPI-R3 SD 目标，确认写盘并选择「安装并重启」。安装包未签名，请只用可信发布附件。
3. 等电脑更新租约后打开 [OpenLepus Router](https://router.local/)。

**证书提示。** 两个页面各自生成证书，无需下载 PEM。仅在上述隔离直连环境、地址正确且唯一错误为未知颁发机构时，才可选择继续。这会跳过身份验证。可对照串口输出核对各自的 SHA-256 指纹，不匹配时停止。

**恢复。** 从启动菜单进入 Web Rescue，用配套包选择「修复并重启」。写入中断用同一文件续写。试启动失败后重启可回到上次确认的系统，首次安装没有旧系统。共享配置不会回滚。恢复原卡前先断电。

## 实验性 ESP32-C2 插座

仅限 HYDIZI HY-ZGCZ008 第 27 批。保持空载、现场看护，使用可信隔离网络。先核对[分区和 Safeboot 要求](../platform/rtos/trial.md#before-a-c2-trial)，备好兼容的原应用。下载 [ESP32-C2 固件](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-esp32c2-app0.bin)，将 `PLUG` 设为插座当前地址并备份配置。

```sh
PLUG='http://REPLACE-WITH-PLUG-IP'
sha256sum openlepus-v0.0.1-esp32c2-app0.bin
curl -fsS -e "$PLUG/" "$PLUG/dl" -o settings.dmp
wc -c settings.dmp
```

将摘要与 [SHA256SUMS](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/SHA256SUMS) 对照。离线保存 `settings.dmp`，它只含配置。确认备份成功并能进入恢复页面后，通过厂商升级页进入 Safeboot，上传 `.bin`，保留文件系统。**这会覆盖原应用。** 重启后在上游网络查看系统信息。

```sh
curl -fsS "$PLUG/hardware" | jq "{chip, arch, cores, cpu_hz, flash_bytes, kernel, idf}"
```

插座以 STA 连接上游，以 SoftAP 共享网络。用上游 Wi-Fi 密码连接 `OpenLepus-Plug`，自动获取 IP 和 DNS。

<details>
<summary>录屏中的 auto-dhcp（可选）</summary>

普通电脑跳过。仅供独立网络和挂载命名空间内的实验终端使用。要求 wlan0 已连热点、无其他 DHCP 客户端，/run 为私有 tmpfs，/etc/resolv.conf 指向其中的 systemd/resolve/stub-resolv.conf。脚本用 BusyBox 获取租约，设置地址、默认路由和 DNS。

```sh
cat >auto-dhcp <<'EOF'
#!/bin/sh
set -eu
case "$1" in bound|renew) ;; *) exit 0 ;; esac
test "$interface" = wlan0
test "$subnet" = 255.255.255.0
test "$router" = "$serverid" && test "$dns" = "$serverid" || exit 1
for ns in net mnt; do
  init=$(readlink "/proc/1/ns/$ns")
  test "$(readlink "/proc/self/ns/$ns")" != "$init"
done
test "$(stat -f -c %T /run)" = tmpfs
ip addr replace "$ip/24" dev "$interface"
ip route replace default via "$router" dev "$interface"
printf 'nameserver %s\n' "$dns" >/run/systemd/resolve/stub-resolv.conf
printf '%s   %s\naddress   %s\ngateway   %s\nDNS       %s\nlease     %s s\n' "$interface" "$1" "$ip" "$router" "$dns" "$lease"
EOF
chmod 700 auto-dhcp
busybox udhcpc -n -q -i wlan0 -O dns -s ./auto-dhcp
```

</details>

以下命令查看热点、DNS 和电压、电流、功率。按需替换 `wlan0`。

```sh
iw dev wlan0 link | grep SSID
cat /etc/resolv.conf
dig +short openlepus.plug A
curl -fsS http://openlepus.plug/hardware | jq "{mv, ma, mw}"
```

在 [管理页](http://openlepus.plug/) 查看电压曲线。录屏用一次限量下载演示上网。

```sh
curl -4fsS --interface wlan0 --range 0-2097151 --max-time 22 -o /dev/null \
  -w "HTTP %{http_code}   %{size_download} bytes   %{speed_download} B/s\n" \
  https://mirrors.tuna.tsinghua.edu.cn/debian/dists/stable/main/binary-amd64/Packages.xz
```

**恢复。** 任何能访问管理页的人都能控制插座。保持空载，打开[恢复页](http://openlepus.plug/recovery)，选择 **Restart into Safeboot**，上传原应用，不格式化。确认版本、配置、恢复入口和输出关闭后再接负载。
