<p align="center">
  <img src="assets/brand/logo.svg" width="360" alt="OpenLepus">
</p>

<p align="center">
  <a href="https://github.com/openlepus/openlepus/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/ci.yml/badge.svg?branch=main" alt="main 分支的持续集成"></a>
  <a href="https://github.com/openlepus/openlepus/actions/workflows/guest.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/guest.yml/badge.svg?branch=main" alt="main 分支的 ARM64 整机测试"></a>
  <a href="https://coveralls.io/github/openlepus/openlepus?branch=main"><img src="https://coveralls.io/repos/github/openlepus/openlepus/badge.svg?branch=main" alt="main 分支的代码行覆盖率"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache_2.0-blue" alt="Apache 2.0 许可证"></a>
</p>

<p align="center"><a href="README.md">English</a> · 简体中文</p>

# OpenLepus OS

OpenLepus 是用 MoonBit 编写的开源家用路由器操作系统。通过网线连接设备，就能在本地 Web 界面管理路由器。首次访问无需联网或同步时钟。

[**v0.0.1-rc.1**](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.1) 提供两种试用方式。BPI-R3 有线路由器在内存中运行，实验性 ESP32-C2 插座可试用五分钟。插座试用会覆盖原应用，结束后须手动恢复。

[首次使用与恢复](docs/getting-started_zh_CN.md) · [平台与限制](docs/platforms.md) · [发布验收](docs/first-release.md)

> [!WARNING]
> 仅在下文列出的 BPI-R3（2 GB DDR4）和 HYDIZI HY-ZGCZ008 智能插座（第 27 批）上做过真机测试，其他硬件尚未实测。写入前请核对型号、硬件版本和存储布局，离线备份原固件和配置，并确认能按[恢复指南](docs/getting-started_zh_CN.md)恢复。请保留原 TF 卡，用备用卡测试。插座试用会覆盖主应用，结束后需要手动恢复。
>
> 有线版管理界面无需登录，任何能访问页面的人都能管理路由器。请使用隔离的可信局域网，并通过可信串口核对证书指纹。

## 浏览器安装演示

BPI-R3 QEMU 演示在 Linux 启动前进入 Web Rescue。验证镜像使用全新 TF 卡引导。如果固件已内置 Rescue，可以直接进入，无需单独的引导卡。该镜像仍待真机验收。

1. 按下方手册启动隔离的 QEMU 环境。工具自动启动 Chrome，在临时环境中信任两张设备证书，保持 WAN 断开。
2. 打开 [Web Rescue](https://rescue.local)，选择签名安装包，核对 BPI-R3 SD 目标和版本。勾选写盘确认框，点击「安装并重启」。
3. 在浏览器中查看写入和校验进度。保持网线连接，等待电脑更新租约。正式系统就绪后，浏览器会自动打开[路由管理页面](https://router.local)。

两个 `.local` 名称都通过有线局域网内的 mDNS 解析。Rescue 用 DHCPv4 为电脑分配地址，通过 HTTPS 提供安装页面。正式系统接管后发布 `router.local`，并提供常规 DNS 服务。

[QEMU 操作手册（人工与 Agent）](docs/showcase_zh_CN.md) · [Compact SD 布局与恢复流程](docs/bpi-r3-hardware.md#compact-sd)

![QEMU 实录（已缩短等待时间）：选择安装包、确认写盘、重启并进入路由管理页面](assets/demo/rescue-zh-CN.gif)

## 路由器功能

- 通过 DHCPv4 分配局域网地址。即使外网中断，也能解析本地租约中的主机名。
- 通过 DHCP 获取 WAN 配置或使用静态地址，向上游转发 DNS 查询，并通过 NAT 转发 IPv4 流量。
- 试用新的 LAN 设置，重新连接后确认。即使关闭管理页面，试用到期后路由器也会自动恢复原配置。
- 重启后保留已确认的设置和仍有效的租约。恢复出厂设置时保留设备身份。

<details>
<summary>查看外网中断与恢复时的管理界面（14 秒，模拟数据）</summary>

![上游网络中断后恢复，局域网租约始终可见。](assets/demo/dashboard-zh-CN.gif)

</details>

## 分层架构

Linux 路由器用独立进程运行网络服务。Web Rescue 和 [ESP32-C2 智能插座](platform/rtos/)则各自在事件循环中运行网络服务。Web Rescue 仅在 UEFI 或 U-Boot 救援模式下运行。

![路由器、Web Rescue 和 IoT 智能插座各自运行网络服务，共用可移植的 MoonBit 核心。](docs/diagrams/architecture-zh-CN.svg)

> **纯粹为了好玩，我们把智能插座改成了 Wi-Fi 路由器。** [真机实测](platform/rtos/trial.md#comparing-intermediate-queue-limits)表现还不错。电脑连上插座的热点后，HTTPS 下载和上传速率的中位数分别达到 3.73 和 3.01 Mbit/s，计时包含建立连接的时间。

<details>
<summary>两台测试设备的芯片、硬件配置与固件</summary>

| 项目 | [Banana Pi BPI-R3](https://docs.banana-pi.org/en/BPI-R3/BananaPi_BPI-R3) 路由器开发板 | HYDIZI HY-ZGCZ008 计量智能插座（第 27 批） |
| --- | --- | --- |
| 实物照片 | ![Banana Pi BPI-R3 路由器开发板](assets/hardware/bpi-r3.webp) | ![HYDIZI HY-ZGCZ008 计量智能插座](assets/hardware/hy-zgcz008.webp) |
| 主控 | 联发科 MT7986（Filogic 830），四核 Arm Cortex-A53，最高 2 GHz | 乐鑫 [ESP32-C2](https://documentation.espressif.com/esp8684_datasheet_en.pdf) v2.0，单核 32 位 RISC-V，120 MHz，26 MHz 晶振 |
| 内存 | 2 GB DDR4 | 272 KB SRAM，其中 16 KB 用作缓存 |
| 存储 | 8 GB eMMC、128 MB SPI NAND、microSD 卡槽 | 4 MiB Flash，实机读出的 Flash ID 为 `1640C8` |
| 网络与外设 | MT7531A 交换芯片、5 个千兆网口、2 个 2.5 GbE SFP 接口、双频 Wi-Fi 6 | 2.4 GHz Wi-Fi、继电器（GPIO6）、BL0942 电量计量芯片（UART1） |
| OpenLepus 真机测试 | 从 TF 卡启动 Linux，使用 1 个有线 WAN 口和 4 个桥接 LAN 口 | ESP-IDF v5.5.5 / FreeRTOS，测试了接入 Wi-Fi、配网热点、热点与上行并用、电源控制和用电计量 |

表中列出的是硬件规格。[BPI-R3 有线测试](docs/bpi-r3-hardware.md)未覆盖板载 Wi-Fi 和 SFP。

这只插座出厂预装 Tasmota 15.5.0 中文定制版，后来刷入了修复 Flash 快速读取问题的 Tasmota 16.1.0 定制版。[OpenLepus 真机试验](platform/rtos/trial.md)保留了 832 KiB 的 Safeboot 恢复分区，在 2,880 KiB 的应用分区中运行，另有 320 KiB 的文件系统。试验结束后已恢复并核对备份。

</details>

Sans-I/O 协议处理报文、事件和时间，平台适配器负责 I/O。运行 FreeRTOS 的智能插座在配网模式下与路由器复用 DHCPv4 和 DNS 规则。

[了解架构](docs/architecture.md) · [比较平台能力](docs/platforms.md)

## 设计问答

### 已有成熟的 DHCP、DNS、mDNS 和 HTTP 服务，为什么还要自己开发？

许多现成服务依赖操作系统提供的套接字、文件和进程。Linux 尚未启动时，Web Rescue 就需要响应 HTTP 请求。在 UEFI 下，它还可以给直连电脑分配地址并通过 mDNS 发布 `rescue.local`。OpenLepus 把协议决策与 I/O 分开，既能在固件中复用协议逻辑，也能把同一个救援服务编译到 UEFI 和 U-Boot。传输层仍然复用 lwIP 等现有库。

### Web Rescue 有了 mDNS，为什么还保留 DHCP？

mDNS 负责解析 `rescue.local`。DHCP 通过短租约给直连电脑分配 IPv4 地址，无需依赖电脑自动配置链路本地地址。在 Compact SD 安装演示中，救援模式不下发默认网关和 DNS 服务器，安装后的路由系统会提供这两项配置。

### 为什么多个 Linux 服务共用一个可执行文件？

多个服务使用相同的 MoonBit 运行时、标准库和第三方依赖。若分别静态链接，每个可执行文件都会包含一份公共代码。即使内容相同，Linux 通常也会为不同文件分别缓存这些代码页。

OpenLepus 使用[多入口可执行文件（multi-call binary）](docs/architecture.md#linux-processes)，让多个命令名指向同一份文件。各服务仍在独立进程中运行，Linux 可以把同一组只读代码页映射到多个进程。每个进程仍需自己的栈、堆和页表。

[早期 ARM64 QEMU 实验](https://github.com/openlepus/openlepus/pull/511)保留独立的 PID 1，让四个服务共用一个可执行文件，其中两个是测试程序。每种布局冷启动十次，五个进程的合计 PSS 中位数从 **3,804 KiB 降至 2,588 KiB，约降 32%**。PSS 按映射同一物理页的进程数分摊该页的驻留内存。

### 为什么要调整多入口可执行文件中的函数布局？

每个服务只使用可执行文件中的一部分代码。Linux 按需映射代码页，但如果函数分布零散，即使启动路径很短，也可能触及大量页面。内核预读可以提前载入附近即将执行的代码，也可能读入用不到的页面。

[稳定通道的 MoonBit 工具链](docs/development.md#moonbit-sdk) 为 ARM64 Linux 生成 C 代码。[Clang 21](docs/development.md#llvm-21) 用 `-Os` 编译生产服务代码，用 `-O2` 编译 PID 1。生产服务的每个函数都放在独立的代码段中，方便 LLD 21 按服务排列函数。

[构建发布镜像](docs/development.md#choosing-a-build-tool) 时，先在 QEMU 中采样启动过程，再重新链接同一个目标文件，把各服务启动时用到的函数集中排列。代码、编译器或优化选项的变化都可能改变符号，因此构建输入变化后要重新采样。输入相同时，使用保存的 `startup.profile` 可以复现布局。

开发、测试和发布用的 Linux 镜像都使用只读 SquashFS 根文件系统。Linux 按需加载可执行文件的代码页。在 [BPI-R3](docs/bpi-r3-hardware.md#compact-sd) 上，U-Boot 会先完整读取压缩后的根文件系统进行校验。代码布局可以减少 Linux 启动时的读取量，但固件仍需校验整份镜像中的根文件系统。

## 参与开发

可以在 Linux 上[体验只读管理界面](docs/development.md#read-only-demo)，或在 [QEMU 中测试路由器](docs/testing.md)。浏览器需要支持 JavaScript 模块。

[贡献指南](CONTRIBUTING.md) · [开放议题](https://github.com/openlepus/openlepus/issues)

## 许可证

除另有说明外，代码和文档采用 [Apache 2.0 许可证](LICENSE)。镜像内第三方组件的许可证见[固件声明](docs/firmware-licenses.md)。
