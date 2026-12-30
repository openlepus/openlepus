<p>
  <img src="assets/brand/logo.svg" width="286" alt="OpenLepus">
</p>

<p>
  <a href="https://github.com/openlepus/openlepus/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/ci.yml/badge.svg?branch=main" alt="main 分支的持续集成"></a>
  <a href="https://github.com/openlepus/openlepus/actions/workflows/guest.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/guest.yml/badge.svg?branch=main" alt="main 分支的 ARM64 整机测试"></a>
  <a href="https://coveralls.io/github/openlepus/openlepus?branch=main"><img src="https://coveralls.io/repos/github/openlepus/openlepus/badge.svg?branch=main" alt="main 分支的代码行覆盖率"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache_2.0-blue" alt="Apache 2.0 许可证"></a>
</p>

<p><a href="README.md">English</a> · 简体中文</p>

# OpenLepus

OpenLepus 是一个开源项目。我们用 MoonBit 开发了家用路由器操作系统 **OpenLepus Router**。通过网线连接设备，就能在本地 Web 界面管理路由器。首次访问无需联网或同步时钟。

[下载 RC2](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.2)，获取 BPI-R3 的 Web Rescue 镜像、配套 Linux 安装包和独立的 ESP32-C2 插座应用。[RC1](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.1) 仍提供内存运行的路由系统和旧版限时插座固件。

[首次使用与恢复](docs/getting-started_zh_CN.md) · [平台与限制](docs/platforms.md) · [发布验收](docs/first-release.md)

> [!WARNING]
> 仅在下文列出的 BPI-R3（2 GB DDR4）和 HYDIZI HY-ZGCZ008 智能插座（第 27 批）上做过真机测试，其他硬件尚未实测。写入前请核对型号、硬件版本和存储布局，离线备份原固件和配置，并确认能按[恢复指南](docs/getting-started_zh_CN.md)恢复。请保留原 TF 卡，用备用卡测试。安装插座应用会覆盖原主应用。新构建无使用时限，请保留原应用以便按需恢复。已发布的 RC1 仍会在五分钟后进入 Safeboot。
>
> 有线版管理界面无需登录，任何能访问页面的人都能管理路由器。安装时请拔掉 WAN，只用网线直连一台可信电脑。

## 没有设备？用 QEMU 体验

在 Linux x86-64 电脑上下载虚拟机文件，按下方指南启动，再用本机浏览器访问。两台虚拟机可以单独运行，无需编译或写卡。

| BPI-R3 路由器模拟器 | ESP32-C3 插座模拟器 |
| --- | --- |
| [![浏览器中的虚拟路由器与 QEMU 串口](assets/demo/qemu-router.gif)](assets/demo/qemu-router.mp4) | [![插座模拟开关与 QEMU 输出的 GPIO 状态](assets/demo/qemu-plug.gif)](assets/demo/qemu-plug.mp4) |
| [下载与启动命令](docs/qemu_zh_CN.md#bpi-r3) · [▶ 录屏（2 分 19 秒）](assets/demo/qemu-router.mp4) | [下载与启动命令](docs/qemu_zh_CN.md#esp32-c3) · [▶ 录屏（45 秒）](assets/demo/qemu-plug.mp4) |
| 用指南中的 Chromium 命令打开 Web Rescue，安装 Linux，再访问管理页。 | 打开 `http://127.0.0.1:18184/` 操作模拟继电器。无法测试真机 Wi-Fi、上网转发或电压。 |

## 在 BPI-R3 上安装

本地构建已在 256MB、8GB 和 32GB 卡上通过安装测试，其中 256MB 和 32GB 卡还通过了升级中断和回滚测试。

1. [核对下载文件](docs/getting-started_zh_CN.md)，把解压后的 Rescue 镜像写入备用 TF 卡，断电后[设置 SW1 从 TF 卡启动](docs/getting-started_zh_CN.md#bpi-r3-安装与修复)。继续前请阅读[首次访问提示](docs/getting-started_zh_CN.md#首次访问)。
2. 打开 [Web Rescue](https://rescue.local)，选择来源可信、与镜像配套的无签名安装包，核对 BPI-R3 SD 目标和版本。勾选写盘确认框，点击「安装并重启」。
3. 在浏览器中查看写入和校验进度。保持网线连接，等待电脑更新租约。正式系统就绪后，打开[路由管理页面](https://router.local)，此时可能再次出现证书警告。

两个 `.local` 名称都通过有线局域网内的 mDNS 解析。Rescue 用 DHCPv4 为电脑分配地址，通过 HTTPS 提供安装页面。正式系统接管后发布 `router.local`，并提供常规 DNS 服务。

[Compact SD 布局与恢复流程](docs/bpi-r3-hardware.md#compact-sd)

[观看 BPI-R3 真机录屏（MP4，3 分 21 秒）](assets/demo/bpi-r3.mp4) · [Web Rescue 实机截图](assets/demo/bpi-r3-rescue.png)

视频从 Linux 下写入 256MB TF 卡开始，展示 BPI-R3 实机从 U-Boot 进入 UEFI Web Rescue、安装 Linux 和打开管理页的过程。浏览器和精选串口日志同步显示。写卡和回读等待已加速。录制使用 RC2 之后的本地构建，文件名和盘符请以实际环境为准。

## 路由器功能

- 通过 DHCPv4 分配局域网地址。即使外网中断，也能解析本地租约中的主机名。
- 通过 DHCP 获取 WAN 配置或使用静态地址，向上游转发 DNS 查询，并通过 NAT 转发 IPv4 流量。
- 试用新的 LAN 设置，重新连接后确认。即使关闭管理页面，试用到期后路由器也会自动恢复原配置。
- 重启后保留已确认的设置和仍有效的租约。恢复出厂设置时保留设备身份。

<p align="center">
  <img src="assets/demo/bpi-r3-zh-CN.png" width="320" alt="在 390 像素宽的浏览器中访问 BPI-R3，滚动到系统信息时，OpenLepus Router 标志和状态栏仍然可见。">
</p>

## 分层架构

Linux 路由器用独立进程运行网络服务。Web Rescue 和 [ESP32-C2 智能插座](platform/rtos/)则各自在事件循环中运行网络服务。Web Rescue 仅在 UEFI 或 U-Boot 救援模式下运行。

![路由器、Web Rescue 和 IoT 智能插座各自运行网络服务，共用可移植的 MoonBit 核心。](docs/diagrams/architecture-zh-CN.svg)

> **纯粹为了好玩，我们把智能插座改成了 Wi-Fi 路由器。** [真机实测](platform/rtos/trial.md#comparing-intermediate-queue-limits)表现还不错。电脑连上插座的热点后，HTTPS 下载和上传速率的中位数分别达到 3.73 和 3.01 Mbit/s，计时包含建立连接的时间。

## 实测硬件

| 项目 | [Banana Pi BPI-R3](https://docs.banana-pi.org/en/BPI-R3/BananaPi_BPI-R3) 路由器开发板 | [HYDIZI HY-ZGCZ008](https://shop584181904.taobao.com/) 计量智能插座（第 27 批） |
| --- | --- | --- |
| 实物照片 | ![Banana Pi BPI-R3 路由器开发板](assets/hardware/bpi-r3.webp) | ![HYDIZI HY-ZGCZ008 计量智能插座](assets/hardware/hy-zgcz008.webp) |
| 主控 | 联发科 MT7986（Filogic 830），四核 Arm Cortex-A53，最高 2 GHz | 乐鑫 [ESP32-C2](https://documentation.espressif.com/esp8684_datasheet_en.pdf) v2.0，单核 32 位 RISC-V，120 MHz，26 MHz 晶振 |
| 内存 | 2 GB DDR4 | 272 KB SRAM，其中 16 KB 用作缓存 |
| 存储 | 8 GB eMMC、128 MB SPI NAND、microSD 卡槽 | 4 MiB Flash，实机读出的 Flash ID 为 `1640C8` |
| 网络与外设 | MT7531A 交换芯片、5 个千兆网口、2 个 2.5 GbE SFP 接口、双频 Wi-Fi 6 | 2.4 GHz Wi-Fi、继电器（GPIO6）、BL0942 电量计量芯片（UART1） |
| OpenLepus 真机测试 | 从 TF 卡启动 Linux，使用 1 个有线 WAN 口和 4 个桥接 LAN 口 | ESP-IDF v5.5.5 / FreeRTOS，测试了接入 Wi-Fi、配网热点、热点与上行并用、电源控制和用电计量 |

表中列出的是硬件规格。[BPI-R3 有线测试](docs/bpi-r3-hardware.md)未覆盖板载 Wi-Fi 和 SFP。

HYDIZI 链接指向[设备资料页](https://templates.blakadder.com/HYDIZI_HY-ZGCZ008.html)列出的宏盈电子淘宝店。请以实物为准，核对批次和计量硬件。

[观看插座真机刷写与上网测试（MP4，2 分 20 秒）](assets/demo/hy-zgcz008.mp4) · [刷写前检查与恢复](docs/getting-started_zh_CN.md#实验性-esp32-c2-插座)

这只插座出厂预装 Tasmota 15.5.0 中文定制版，后来刷入了修复 Flash 快速读取问题的 Tasmota 16.1.0 定制版。[OpenLepus 真机试验](platform/rtos/trial.md)保留了 832 KiB 的 Safeboot 恢复分区，在 2,880 KiB 的应用分区中运行，另有 320 KiB 的文件系统。试验结束后已恢复并核对备份。

Sans-I/O 协议处理报文、事件和时间，平台适配器负责 I/O。运行 FreeRTOS 的智能插座在配网模式下与路由器复用 DHCPv4 和 DNS 规则。

[了解架构](docs/architecture.md) · [比较平台能力](docs/platforms.md)

## 已知问题

**大容量 TF 卡。** Linux 可能提示备份 GPT 的位置异常。请保留原位置，移到卡尾会导致 Rescue 无法识别分区布局。剩余空间暂不分配。

**BPI-R3 从 TF 卡启动。** 在一张新买的 32GB 卡上，U-Boot 偶尔会在 Linux 启动前读不到环境变量或 FIT 镜像。Compact 启动固件 RC2 将 U-Boot 读卡频率限制在 25 MHz 以内，同一张卡随后[通过了多次启动测试](https://github.com/openlepus/openlepus/issues/328#issuecomment-8212200311)。根因仍未确认。如需换用已验证的备用卡，请先断电。

## Q & A

### 已有成熟的 DHCP、DNS、mDNS 和 HTTP 服务，为什么还要自己开发？

Linux 启动前，Web Rescue 就要响应 HTTP 请求，而许多现成服务依赖的套接字、文件和进程接口在固件中并不齐全。OpenLepus 把协议逻辑与 I/O 分开，让 [UEFI 和 U-Boot](docs/architecture.md#web-rescue) 能运行同一套救援程序，也让 Linux 路由器和 FreeRTOS 插座能共用 DHCP 和 DNS 规则。传输层仍然复用 lwIP 等现有库。

### Web Rescue 有了 mDNS，为什么还保留 DHCP？

mDNS 能告诉电脑 `rescue.local` 对应哪个地址，但电脑自己也需要一个地址。[UEFI 下的 Web Rescue](docs/architecture.md#web-rescue) 通过 DHCP 给直连电脑分配一个短期有效的 IPv4 地址。即使电脑没有自动配置链路本地地址，也能通过 IPv4 打开救援页面。

### 为什么多个 Linux 服务共用一个可执行文件？

如果把每个服务单独静态链接成一个文件，每个文件都会包含一份 MoonBit 运行时和公共库。OpenLepus 让多个命令名指向[同一个可执行文件](docs/architecture.md#linux-processes)，这就是“多入口”。各服务仍在独立进程中运行，Linux 可以让它们共享同一组只读代码页。

在[早期 ARM64 QEMU 实验](https://github.com/openlepus/openlepus/pull/511)中，四个服务（其中两个是测试程序）共用一个可执行文件，系统的第一个进程（PID 1）单独运行。两种布局各启动十次，五个进程的合计内存占用（PSS）中位数从 **3,804 KiB 降至 2,588 KiB，约降 32%**。PSS 会把共享页的内存占用分摊给使用它的进程，避免重复计数。

### 为什么要调整多入口可执行文件中的函数布局？

Linux 以固定大小的“页”为单位加载代码。例如，启动时要调用的三个小函数本来可以放进一页。如果它们分散在三页上，Linux 就可能要加载三页。[构建发布镜像](docs/development.md#choosing-a-build-tool)时，工具会在 QEMU 中记录启动过程，把启动时用到的函数集中排列，让 Linux 少读几页。Linux 启动前，[BPI-R3 的 U-Boot](docs/bpi-r3-hardware.md#compact-sd) 仍会完整读取压缩后的根文件系统进行校验。

## 参与开发

可以在 Linux 上[体验只读管理界面](docs/development.md#read-only-demo)，或在 [QEMU 中测试路由器](docs/testing.md)。浏览器需要支持 JavaScript 模块。

[贡献指南](CONTRIBUTING.md) · [开放议题](https://github.com/openlepus/openlepus/issues)

## 许可证

除另有说明外，代码和文档采用 [Apache 2.0 许可证](LICENSE)。镜像内第三方组件的许可证见[固件声明](docs/firmware-licenses.md)。
