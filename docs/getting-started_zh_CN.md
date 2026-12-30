# 首次使用与恢复

[English](getting-started.md) · 简体中文

先核对文件。[RC2](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.2) 安装版有六个附件，[RC1](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.1) 有五个附件，路由器使用下方的 Live 步骤。将同一版本的全部附件下载到空目录，核对 `manifest.json` 中的硬件和源码版本。任何一项不符都应停止。

## 如何核对下载文件和设备身份

在下载目录运行 `sha256sum SHA256SUMS`，把完整结果与可信发布记录中的摘要比对。一致后再运行 `sha256sum -c SHA256SUMS`，确认五项均显示 `OK`（RC1 为四项）。如果校验文件和固件一起被替换，只检查第二步无法发现问题。

### 首次访问

无需下载或导入 PEM 文件。Web Rescue 和 Linux 分别生成证书，因此 Chrome 可能提示两次“您的连接不是私密连接”，先是 `https://rescue.local/`，安装重启后是 `https://router.local/`。

首次安装时，拔掉 WAN 和其他网线，只用网线直连一台可信电脑。核对地址。如果 Chrome 提示证书颁发机构不受信任（`NET::ERR_CERT_AUTHORITY_INVALID`），可以点击「高级」，再选择「继续前往」对应地址。这样会跳过设备身份验证。若地址或错误类型不符、网络中还有其他设备，或浏览器未提供继续选项，请停止操作。

如需验证设备身份，请将浏览器证书详情中的 SHA-256 指纹与对应的可信串口输出（3.3 V，115200 8N1）逐字节比对。大小写和冒号不影响结果。指纹不匹配时请停止操作。

如果自行编译 Compact 安装包，请参见[如何核对自编译安装包](showcase_zh_CN.md#核对自编译安装包)。

## BPI-R3 安装与修复

使用 2 GB DDR4 开发板，保留原卡和离线备份。以下步骤需要同一次构建的两个配套文件。

1. **写入镜像会清除所选卡上的数据。** 解压 `openlepus-v0.0.1-bpi-r3-rescue.img.gz`，将原始镜像写入备用 TF 卡，至少需要 491520 个 512 字节扇区。写完后校验。即使使用 8GB 或 32GB 卡，也请拒绝格式化、扩容或移动备份 GPT 的提示。

   视频中的 `bpi-r3-sd.img.gz` 是压缩的 Rescue 启动镜像。解压后写入整张卡。`compact-1.olup` 是 Linux 安装包，留在电脑上，稍后通过网页上传。`SHA256SUMS` 用于核对下载。以下 Linux 命令使用 RC2 的实际文件名。

   ```sh
   gzip -dk openlepus-v0.0.1-bpi-r3-rescue.img.gz
   lsblk -o NAME,TRAN,RM,SIZE,MOUNTPOINTS
   ```

   对照插卡前后的输出，确认读卡器和容量，先卸载卡上所有已挂载的分区。将下方 `/dev/sdX` 换成实际的整盘设备路径，不能填分区或照抄视频中的盘符。无法确认时请停止。

   ```sh
   card=/dev/sdX
   image=openlepus-v0.0.1-bpi-r3-rescue.img
   sudo dd if="$image" of="$card" bs=4M oflag=direct conv=fsync status=progress &&
     sudo cmp -n "$(stat -c%s "$image")" "$image" "$card" && echo OK
   ```

   看到 `OK` 后安全弹出卡。

2. **从 TF 卡启动**

   **先断电**，记下原拨码位置。找到 DC 12V 电源接口旁的蓝色 **SW1**，按下图将 **A、B、C、D 全部拨到高位（↑ ↑ ↑ ↑）**，插入写好的 TF 卡。A 和 B 选择 SD 启动，D 将接口切到 SD 卡，C 保持图示位置。

   ![BPI-R3 的蓝色 SW1，四个白色拨杆均在高位](https://docs.banana-pi.org/picture/bpi-r3-jumper-all-high.png)

   图片来自 [Banana Pi 官方入门指南](https://docs.banana-pi.org/en/BPI-R3/GettingStarted_BPI-R3)。

3. 保持 WAN 断开并隔离局域网。只接一台可信电脑，自动获取 IPv4 地址和 DNS。上电后打开 `https://rescue.local`。局域网内任何能访问页面的人都可以确认写盘。
4. 选择可信来源的 `openlepus-v0.0.1-bpi-r3-linux.olup`。安装包未签名。核对 BPI-R3 SD 目标和清单中的版本，勾选写盘确认框，点击「安装并重启」。必要时重新获取有线网络地址。打开 `https://router.local`，按[首次访问](#首次访问)的说明处理 Linux 的证书提示。
5. 升级或修复时，在启动菜单选择 **Web Rescue**，上传配套安装包并确认「修复并重启」。写入中断后使用同一文件续写。如果新系统试启动时卡住，断电重启可回到上一次已确认的系统。首次安装没有旧系统可回退。共享设置不会随系统回滚。如需回到原系统，请断电换回原卡。

## BPI-R3 有线 Live

使用 2 GiB 开发板，确认现有 SD 启动配置和 U-Boot 版本符合发布说明。保持拨码和工作卡不变。FIT 在内存中启动，切勿写入卡中。

1. 隔离全部 LAN 口。TFTP 没有身份验证，任何能访问管理页面的人都能管理路由器。将可信电脑接在紧邻 WAN 的 LAN 口。离线使用时不要连接 WAN。
2. 通过可信的 3.3 V UART（115200 8N1）中断自动启动，按发布说明中 **BPI-R3** 一节操作。两处板端地址都替换为电脑所在子网的同一个空闲地址。不要保存 U-Boot 环境。
3. 启动前对照本次发布记录核对传输长度、CRC32 和内存中的完整 SHA-256。出错时复位。启动后自动获取 IPv4 和 DNS，打开 `https://10.42.0.1/`，对照本次串口输出核验完整证书指纹。无法核对或不匹配时停止。
4. 检查 LAN 租约和网络诊断。接入可信上游后可测试路由。试用网络设置时，在 30 秒内确认，或等待超时回滚后按原设置重新连接。
5. 重新上电并让开发板自动启动原系统。Live 设置将全部丢失。核对原证书和设置。

## 实验性 ESP32-C2 插座

**上传应用会覆盖唯一的主应用。** 刷写 HYDIZI HY-ZGCZ008 第 27 批插座时，请保持空载并在现场看护。管理界面仅应在可信的隔离网络中使用。逐项核对发布说明中的硬件、分区、Safeboot 和 Wi-Fi 要求。离线保存私有配置备份和兼容的原应用，并用可信摘要核验原应用。上传前确认浏览器能访问恢复界面。任何一项不确定都应停止。

[真机录屏](../assets/demo/hy-zgcz008.mp4)左侧是管理页面，右侧是 Linux 终端。命令中的 `$PLUG` 是插座在上游网络中的管理地址（含 `http://`，末尾不加斜杠）。`settings.dmp` 只备份配置，恢复固件还需要原应用。参见[本次实机测试结果](../platform/rtos/trial.md#recorded-v001-hardware-run)。

在厂商升级页面上传 `openlepus-v0.0.1-esp32c2-app0.bin`，保留 Safeboot 和文件系统。重启后，[热点版](../platform/rtos/trial.md)会同时启用两种 Wi-Fi 角色，没有使用时限。

- 无线客户端（STA）沿用已保存的配置连接上游 Wi-Fi。
- 无线接入点（SoftAP）提供 `OpenLepus-Plug` 热点，供电脑访问管理页和公网。配网热点（Setup AP）需要单独构建。

用上游 Wi-Fi 密码连接热点，IPv4 和 DNS 均保持自动获取。插座通过 DHCP 下发地址、网关和 DNS 服务器。录屏中的 `auto-dhcp` 是隔离测试环境的脚本，普通电脑和手机无需安装。

打开 `http://openlepus.plug/`，展开 **DHCP 服务器** 和 **DNS 服务** 查看租约与应答计数。在电源面板选择 **电压** 查看最近 60 秒的曲线。分享密码会同时开放两个网络。每次加载页面后首次开关需确认，任何能访问管理界面的人都能控制插座。

如需恢复，请先移除负载，打开 `http://openlepus.plug/recovery`，确认 **Restart into Safeboot**。任何能访问管理页面的人都能发起恢复。进入 Safeboot 后，上传备份的原应用，不要格式化文件系统。接回负载前请核对版本、配置和恢复入口，并确认输出已关闭。

虚拟机安装演示见单独的 [QEMU 操作手册](showcase_zh_CN.md)。
