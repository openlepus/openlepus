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

**一套网络核心，从固件到 Web。**

OpenLepus 是一个使用 MoonBit 全栈开发的开源项目。它的家用路由器操作系统 **OpenLepus Router** 支持在 Linux 启动前通过浏览器安装和修复系统。用网线直连 BPI-R3 即可访问 Web Rescue，无需连接互联网。

⚡ **无用之用 · 把智能插座刷成路由器**

我们让一只仅有 272 KB SRAM 的 ESP32-C2 智能插座运行了与路由器相同的 DHCP 和 DNS 核心逻辑。插座一边连接上游 Wi-Fi，一边提供热点。电脑连上热点后，就能自动获取网络配置并通过插座访问互联网。

这项实验展示了网络核心的可移植性。**仅作技术演示，不建议用插座替代日常路由器。** [观看真机录屏（2:13）](#把智能插座刷成路由器)

> [!NOTE]
> **v0.0.1 处于可行性验证阶段。** 目前只在下列硬件上验证了安装、联网和管理等基本流程，尚未经过长期生产环境验证。建议使用备用设备或模拟器体验。

[↓ RC3 发布附件](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.3) · [▶ 观看录屏](#如何使用) · [→ 首次使用与恢复](docs/getting-started_zh_CN.md)

## OpenLepus 系统架构

Linux 路由器、启动前的 Web Rescue 和 FreeRTOS 应用共用 MoonBit 网络协议代码。协议层处理报文和定时事件，平台适配层负责收发数据。浏览器界面使用 MoonBit JS，与设备端共用数据模型和校验规则。

![路由器、Web Rescue 和 IoT 智能插座各自运行网络服务，共用可移植的 MoonBit 核心。](docs/diagrams/architecture-zh-CN.svg)

Linux 为各项网络服务运行独立进程。Web Rescue 只在 UEFI 或 U-Boot 救援模式下运行，与 FreeRTOS 应用一样，使用事件循环调度服务。[架构详解](docs/architecture.md)

## 已验证硬件

下表区分硬件规格和实测功能。其他型号、批次及硬件版本尚未验证。

| 项目 | [Banana Pi BPI-R3](https://docs.banana-pi.org/en/BPI-R3/BananaPi_BPI-R3) 路由器开发板 | [HYDIZI HY-ZGCZ008](https://item.taobao.com/item.htm?id=788172919569) 计量智能插座（第 27 批） |
| --- | --- | --- |
| 实物照片 | ![Banana Pi BPI-R3 路由器开发板](assets/hardware/bpi-r3.webp) | ![HYDIZI HY-ZGCZ008 计量智能插座](assets/hardware/hy-zgcz008.webp) |
| 主控 | 联发科 MT7986（Filogic 830），四核 Arm Cortex-A53，最高 2 GHz | 乐鑫 [ESP32-C2](https://documentation.espressif.com/esp8684_datasheet_en.pdf) v2.0，单核 32 位 RISC-V，120 MHz，26 MHz 晶振 |
| 内存 | 2 GB DDR4 | 272 KB SRAM，其中 16 KB 用作缓存 |
| 存储 | 8GB eMMC、128 MB SPI NAND、microSD 卡槽 | 4 MiB Flash，实机读出的 Flash ID 为 `1640C8` |
| 网络与外设 | MT7531A 交换芯片、5 个千兆网口、2 个 2.5 GbE SFP 接口、双频 Wi-Fi 6 | 2.4 GHz Wi-Fi、继电器（GPIO6）、BL0942 电量计量芯片（UART1） |
| 实测功能 | 从 TF 卡启动 Linux，使用 1 个有线 WAN 口和 4 个桥接 LAN 口 | 接入 Wi-Fi、热点共享上网、电源控制和用电计量 |

## 如何使用

[🔌 真机演示](#真机演示) · [💻 QEMU 模拟器演示](#qemu-模拟器演示) · [真机安装注意事项](#真机安装注意事项)

### 真机演示

下载与设备匹配的文件。写入前请阅读[安装注意事项](#真机安装注意事项)。

#### 从 TF 卡启动 BPI-R3 并安装 Linux

下载 [Rescue 启动镜像](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-rescue.img.gz) · [Linux 安装包](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-linux.olup)<br>
3:21 · [安装与修复](docs/getting-started_zh_CN.md#bpi-r3-安装与修复) · [MP4](assets/demo/bpi-r3.mp4)

<table><tr><td width="640">

https://github.com/user-attachments/assets/67e74099-fc1c-42b1-b03d-717cdad0fb93

</td></tr></table>

录屏缩短了写卡和回读的等待时间。[Web Rescue](assets/demo/bpi-r3-rescue.png) · [手机管理界面](assets/demo/bpi-r3-zh-CN.png)

#### 把智能插座刷成路由器

下载 [ESP32-C2 固件](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-esp32c2-app0.bin)<br>
2:13 · [刷写与恢复](docs/getting-started_zh_CN.md#实验性-esp32-c2-插座) · [MP4](assets/demo/hy-zgcz008.mp4)

<table><tr><td width="640">

https://github.com/user-attachments/assets/61373853-1943-4a81-abc4-431b810fc1fc

</td></tr></table>

### QEMU 模拟器演示

在 x86-64 Linux 上选择一组附件，按[录屏命令](docs/qemu_zh_CN.md)启动，用本机浏览器访问。

#### 在虚拟路由器上通过 Web Rescue 安装 Linux

另需上方路由器的两份文件。下载 [BPI-R3 模拟器](https://github.com/openlepus/emulator/releases/download/v0.3.0/openlepus-emulator-v0.3.0-linux-x86_64.tar.gz) · [QEMU Rescue EFI](https://github.com/openlepus/emulator/releases/download/qemu-v0.0.1-rc.2/openlepus-qemu-rescue-v0.0.1-rc.2.tar.gz)<br>
2:19 · [启动命令](docs/qemu_zh_CN.md#bpi-r3) · [MP4](assets/demo/qemu-router.mp4)

<table><tr><td width="640">

https://github.com/user-attachments/assets/3ead4527-2b4b-47cd-99e6-a455da617c34

</td></tr></table>

#### 在浏览器中控制虚拟插座的继电器

下载 [乐鑫 QEMU](https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/qemu-riscv32-softmmu-esp_develop_9.2.2_20261109-x86_64-linux-gnu.tar.xz) · [ESP32-C3 虚拟机包](https://github.com/openlepus/emulator/releases/download/plug-qemu-v0.0.1/openlepus-plug-qemu-esp32c3-v0.0.1.tar.gz)<br>
0:45 · [运行 ESP32-C3 模拟器](docs/qemu_zh_CN.md#esp32-c3) · [MP4](assets/demo/qemu-plug.mp4)

<table><tr><td width="640">

https://github.com/user-attachments/assets/2265beca-054b-4bdc-98f2-6d82d74a0fce

</td></tr></table>

### 真机安装注意事项

> [!WARNING]
> 写入前先核对型号、硬件版本和存储布局，离线备份原固件和配置，确认能够[恢复设备](docs/getting-started_zh_CN.md)。写卡会清除所选卡上的数据。请保留原卡，使用备用 TF 卡。刷写 ESP32-C2 应用会覆盖原应用，请保持空载并在现场看护。
>
> 有线管理页面无需登录。安装时拔掉 WAN 和其他网线，只用网线直连一台可信电脑。

BPI-R3 真机和 QEMU 共用同一版本的 Rescue 原始镜像和 Linux 安装包。真机写卡使用解压后的原始镜像。替换过启动组件的 `sd.img` 仅供 QEMU 使用。

按[写卡和 SW1 拨码说明](docs/getting-started_zh_CN.md#bpi-r3-安装与修复)启动，在 [Web Rescue](https://rescue.local/) 上传配套的无签名 Linux 包。重启后打开[路由器管理页](https://router.local/)。两个页面会分别提示[证书警告](docs/getting-started_zh_CN.md#首次访问)。

## 已知问题与限制

**BPI-R3 网络接口与存储。** 仅验证了有线以太网，板载 Wi-Fi 和 SFP 尚未测试。安装测试使用了 256MB、8GB 和 32GB 的 TF 卡，其中 256MB 和 32GB 卡还做过升级中断和回滚测试。[查看各平台支持范围](docs/platforms.md)

**插座模拟器。** ESP32-C3 虚拟机支持管理页面和模拟继电器。Wi-Fi、网络转发和电压计量仍需在 ESP32-C2 真机上验证。

**大容量 TF 卡。** Linux 可能提示备份 GPT 的位置异常。请保留原位置，移到卡尾会导致 Rescue 无法识别分区布局。剩余空间暂不分配。

**BPI-R3 从 TF 卡启动。** 在一张新买的 32GB 卡上，U-Boot 偶尔会在 Linux 启动前读不到环境变量或 FIT 镜像。更新后的 Compact 启动固件将 U-Boot 读卡频率限制在 25 MHz 以内，同一张卡随后[通过了多次启动测试](https://github.com/openlepus/openlepus/issues/328#issuecomment-8212200311)。根因仍未确认。如需换用已验证的备用卡，请先断电。

## Q & A

### 如何减少内存占用，又让服务独立运行？

DHCP、DNS 和 HTTP 服务各自运行在独立进程中，却共用[一个多入口可执行文件（multi-call binary）](docs/architecture.md#linux-processes)。镜像只需保存一份 MoonBit 运行时和公共库，Linux 还能让这些进程共享只读代码页。

### 为什么路由器和智能插座能共用网络代码？

[协议核心](docs/architecture.md#portable-core)负责决定如何分配地址、应答查询，平台适配层负责收发数据。这样，修正一条 DHCP 或 DNS 规则时，Linux 和 FreeRTOS 就能同时受益。

### Linux 还没启动，为什么浏览器就能打开救援页面？

BPI-R3 从 TF 卡进入 [Web Rescue](docs/architecture.md#web-rescue) 后，固件通过 DHCP 给直连电脑分配地址，再通过 mDNS 发布 `rescue.local`。即使没有互联网，也无需手动设置 IP 就能访问安装页面。

### 试用网络设置时关掉浏览器，会影响回退吗？

不会。[路由器](docs/architecture.md#application-services)负责计时和回退。即使管理页面断开连接，试用超时后，路由器也会恢复上一次确认的网络设置。

---

除另有说明外，代码和文档采用 [Apache 2.0 许可证](LICENSE)。镜像内第三方组件的许可证见[固件声明](docs/firmware-licenses.md)。
