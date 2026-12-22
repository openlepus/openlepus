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

OpenLepus 是一款开源家用路由器操作系统，通过本地 Web 界面进行管理。当 Linux 无法启动或正常管理页面不可用时，独立运行的 [Web Rescue](#web-rescue) 可提供本地故障诊断；使用已配置的救援固件，还可通过浏览器修复系统。

OpenLepus 内置 **DHCPv4 服务器和 DNS 转发器**。在 Linux 下，两个服务负责分配地址、解析本地域名和向上游转发查询。UEFI Web Rescue 无需启动 Linux，也能在启用可选网络服务后复用同一套协议代码，为直连电脑分配临时地址并解析 `rescue.test`。

> [!WARNING]
> **OpenLepus Linux 已在 BPI-R3 真机上运行。** 图中的 UEFI 和 U-Boot Web Rescue 路径已在 QEMU 中验证。模拟镜像请使用可丢弃的虚拟磁盘，BPI-R3 真机请参照[单独的硬件指南](docs/bpi-r3-hardware.md)。

## 运行原型

在 x86-64 Linux 主机上[准备构建环境](docs/development.md#toolchain)。访问管理页和救援页需启用 JavaScript，浏览器还需支持 WebAssembly 垃圾回收（Wasm GC）和 `js-string` 内置函数。

- [BPI-R3 模拟器](docs/testing.md#install-the-bpi-r3-emulator)通过 MT7986 启动固件从虚拟 microSD（TF）卡启动系统，经 MT7531 交换机验证有线管理、DHCP 和 DNS。
- [独立有线镜像](docs/testing.md#standalone-wired-image)在 QEMU `virt` 上验证内置的 DHCPv4 和 DNS 服务。[有线交互实验](docs/testing.md#wired-device)使用单独的对照镜像，可通过 HTTPS 访问管理页并试用新配置。
- [三虚拟机实验环境](docs/testing.md#open-a-session)提供受控上游、DHCP 客户端和模拟 Wi-Fi，可查看流量并验证超时回退。
- [固件与救援测试](docs/firmware.md#reproduce-the-tests)验证 Web Rescue、签名更新和启动回退。救援页使用 HTTP，仅限在隔离的虚拟网络中访问。

## 外网中断时，局域网还能用吗？

网关停止应答，随后 WAN 租约到期。此时本地 DNS 仍然就绪，局域网管理地址依然可用。获得新租约后，管理页会显示新的网关和 DNS 服务器，以及各项检查的恢复情况。

<details>
<summary>观看 14 秒管理页演示（使用模拟数据）</summary>

![WAN 流量降至零，上游 DNS 超时，局域网的两条租约仍然可见。获取新的 WAN 地址后，流量恢复。](assets/demo/dashboard-zh-CN.gif)

</details>

[使用独立客户端复现外网中断](docs/testing.md#demonstrate-a-wan-outage) · [查看各平台能力边界](docs/baseline.md#capabilities-by-profile)

## 运行环境

[系统架构](docs/architecture.md#architecture-boundaries)将功能逻辑、调用入口、运行时能力和镜像打包分开。各镜像按需启用[不同的服务](docs/architecture.md#service-targets)。同一服务在各平台[支持的操作](docs/architecture.md#platform-scope)也可以不同。例如，UEFI 救援应用可提供本地 DNS 应答，Linux 还可以把查询转发给上游。

![界面接收设备状态并提交请求。Linux 和启动前的 Web Rescue 各自校验请求，复用 MoonBit 决策逻辑。Linux、UEFI、U-Boot 与 Zephyr 适配器分别提供网络和存储能力；RTOS 交换机目前仅在 QEMU 中运行过。](docs/diagrams/architecture-zh-CN.svg)

### FreeBSD ARM64

[FreeBSD ARM64 实验目标](platform/freebsd/)在双网卡虚拟机中运行带认证的 Router 管理界面、OpenLepus DHCP 和 DNS，并通过 IPv4 转发和 PF NAT 路由流量。试用新 LAN 网段后，可在 30 秒内从新管理地址确认。即使 Manager 停止，控制器仍会在超时后回滚。状态仅在本次启动期间保留，尚未验证 BPI-R3 实体网口。

### Zephyr RTOS 交换机

[RTOS 平台](platform/rtos/)提供五端口软件交换机、VLAN、DHCPv4、本地 DNS 和 Web 管理。**目前仅在 QEMU 模拟器中运行验证过**，尚未在物理硬件上验证。其 HTTP 管理接口没有身份认证，仅适用于隔离的实验网络。详见[构建与验证指南](tests/zephyr/README.md)。

### Linux 用户态服务

[独立有线设备和 BPI-R3 镜像](docs/service-management.md#current-images)以及[安装式虚拟设备](docs/firmware.md#choose-a-boot-path)都将管理服务、网络控制器、HTTPS、DHCP、DNS 和 NTP 打包为一个可通过多个名称调用的可执行文件（multi-call ELF）。各服务通过 `/sbin` 下的硬链接直接启动，无需 `lepus` 前缀。普通维护命令放在 `/bin`。程序根据 `argv[0]` 选择角色，再单独检查是否允许启动。PID 1 使用独立的可执行文件。

这种组织方式减少了各个程序中重复打包的公共代码，并允许多个进程共享同一文件的只读代码页，降低存储和内存的重复占用。各角色仍有独立的进程、堆、栈和运行状态。

- **控制面**　PID 1 分别监督 Web 管理服务和网络控制器。网络控制器应用网络配置，并在有线局域网上启动 HTTPS 进程。HTTPS 进程校验请求后，通过 Unix 域套接字向管理服务发送类型化请求。
- **实时看板**　每个页面通过[服务器发送事件（SSE）](docs/reactivity.md#read-only-event-subscription)接收状态更新。使用 HTTP/2 时，多个标签页可以共用一条连接。回退到 HTTP/1.1 时，看板分批读取事件，在两批之间让出连接供其他请求使用。
- **网络服务层**　DHCPv4 服务器在重启后恢复已保存的租约。即使上游不可用，DNS 转发器也能根据租约解析本地域名。网络控制器在进程内运行 OpenLepus 的 WAN DHCP 客户端。

这些设备镜像首次启动时就会运行 OpenLepus 的 DHCPv4 服务器和 DNS 转发器，不会回退到 dnsmasq。[实验性 NTP 进程](docs/time.md#first-implementation-linux-only)仅探测 WAN DHCP 提供的时间源，不调整系统时钟，也不向局域网授时。[对照实验](docs/service-providers.md)保留 dnsmasq 作为参考。

### 维护工具箱

[维护工具箱](https://github.com/openlepus/openlepus/issues/238)的目标是让 Web、命令行、可选 Shell 和自动化程序调用同一套类型化接口。例如，[介质探测逻辑](libs/model/rescue/media_probe.mbt)决定需要读取哪些块。在安装式虚拟系统中，Linux 已通过本地命令和HTTPS 管理页提供只读介质诊断；UEFI 救援应用通过固件读取块。识别出介质布局不代表已验证内容，也不授予写入权限。当前 U-Boot 适配器没有块读取能力。

默认安装镜像不含 Shell。实验性的[维护和开发镜像](docs/firmware.md#installed-maintenance-profile)可包含独立运行的 `/bin/lsh`。0.0.1 仅供功能演示，连接串口后按回车即可进入 Shell，无需密码。请限制设备和串口的物理访问。删除硬链接只能移除入口，要排除 Shell 代码需在构建时关闭该选项。生产系统必须支持仅通过 Web 完成管理和恢复。独立有线设备、BPI-R3 和安装式生产镜像均不含 BusyBox。[旧版串口救援](https://github.com/openlepus/openlepus/issues/17)和隔离的对照实验仍在使用它。

### Web Rescue

Web Rescue 在 Linux 启动前通过 HTTP 提供本地救援页面。从系统盘之外加载时，即使系统盘不可用，也能访问该页面。[UEFI 应用](docs/firmware.md#offline-installation-and-browser-repair)和 [U-Boot standalone 应用](docs/testing.md#verify-standalone-u-boot-rescue-in-qemu)共用同一套 MoonBit 服务，分别构建为 `rescue.efi` 和 `rescue.bin`。默认配置使用固定 IP 地址，提供只读诊断。BPI-R3 QEMU 已验证两种救援入口。真机恢复单独验收。

Web Rescue 不依赖 Linux 管理服务。管理页面不可访问本身不会触发自动进入 Rescue，需使用相应启动路径提供的恢复入口。

在隔离的救援网络中，启用 [DHCPv4](docs/testing.md#dhcp-in-web-rescue) 的 UEFI 固件最多可分配四个短期租约，仅保存在内存中。同时启用[本地 DNS](docs/testing.md#dns-in-web-rescue) 后，客户端可以通过 `http://rescue.test/` 打开救援页面。Web Rescue 不读取 Linux 保存的租约，也不向上游转发 DNS 查询。

若已为设备配置 UEFI 救援固件，还可凭设备授权码上传已签名的系统包。

- **系统安装**　在受支持的空白磁盘上安装 OpenLepus。若安装中断，可使用同一份系统包继续安装。
- **系统恢复**　将镜像写入备用系统槽，保留设备标识和原有设置。

BPI-R3 默认模拟镜像从 TF 卡启动 Linux。[同卡 Web Rescue 的验证进度](https://github.com/openlepus/openlepus/issues/180)与[真机恢复验收](https://github.com/openlepus/openlepus/issues/14)分别跟踪。另一条启动路径使用 [EFI 加载器](docs/firmware.md#efi-recovery)，从 R 槽启动 Linux 恢复系统。

### 设备控制面

[控制面](docs/control-plane.md)在路由器上持续比对期望配置与实际状态，负责恢复网络服务。试用新的 LAN 地址后，即使关闭浏览器或重启 Web 管理服务，路由器也会继续转发流量。未在期限内确认时，网络控制器会恢复原来的地址。

管理页是[设备状态的投影](docs/architecture.md#device-state-and-its-projections)。重新连接时，页面读取当前快照，随后接收更新。设备负责校验每次操作并决定结果。界面通过[类型化消息](docs/i18n.md#resource-bundles)，按所选语言展示结果和剩余时间。启动前，Web Rescue 独立展示固件能够获取的状态。

## 同构设计

[Sans-I/O 协议核心](docs/architecture.md#network-protocol-cores)接收字节、事件和显式传入的时间，返回类型化动作。适配器负责驱动定时器、收发报文并反馈执行结果。按同样的方式分离回滚和诊断决策后，也能脱离设备测试这些规则。

**DHCPv4 和 DNS**　Linux 服务进程与 UEFI Web Rescue 共用 [DHCPv4 租约管理逻辑](libs/model/service/dhcp/)和 [DNS 报文处理逻辑](libs/model/service/dns/)。Linux 使用套接字和持久化存储，UEFI 应用在自己的[事件循环](docs/architecture.md#service-targets)中处理网络报文和定时器。

**网络配置校验**　浏览器与设备控制面共用[配置模型和校验规则](libs/model/settings.mbt)。浏览器在提交前检测 LAN 地址与 DHCP 地址池的冲突。控制面在应用配置前执行相同的校验，并检查现有 DHCP 租约是否已占用该地址。

**系统更新与救援**　使用 Direct EFI 时，浏览器、Linux 更新服务和 Web Rescue 共用 [`.olup` 系统包解析器](libs/model/rescue/stream.mbt)。浏览器展示版本信息，设备验证清单签名后逐块校验并写入镜像。使用旧版 EFI 加载器时，Linux 先验证完整的 `.olst` 系统包再写入。

## 协议规则的形式化验证

OpenLepus 使用 [MoonBit 形式化验证](https://docs.moonbitlang.com/zh-cn/latest/language/verification.html)证明生产代码中的部分关键性质。例如，[配置试用契约](libs/model/service/trial.mbt)要求即使确认恰好在截止时刻到达，也必须选择回滚。测试进一步检查选中了哪份已保存的配置，以及设备是否实际完成恢复。

- **DHCPv4 和 DNS** — ARP 探测只有在观察窗口结束且接收队列排空后，才能继续核对地址归属。DHCP 回复的 IPv4 数据报最多为 1500 字节。DNS-over-TCP 解码后的消息长度必须为正且落在配置范围内。
- **HTTPS** — 验证请求体大小限制、TLS 剩余输入额度，以及 HTTP/2 上传时允许转发最后一个字节的条件。
- **Web Rescue 和服务探针** — 验证 HTTP 请求和事件流的截止时间、DNS 不完整帧的部分判断条件，以及探针延迟回复的时间窗口。

使用项目指定的 SDK 和 Z3 [运行证明](docs/development.md#protocol-proofs)。字节解码、时钟回绕、适配器行为和独立客户端交互由测试覆盖。

## 路线图

- **[网络概览](https://github.com/openlepus/openlepus/issues/5)（虚拟路由器）** 在手机和桌面端查看 WAN 速率、网关响应和客户端观测记录。管理页会标记过期数据，查看历史流量时仍可看到配置试用倒计时。
- **[IPv4 设置](docs/control-plane.md#wired-ipv4-changes)（虚拟路由器）** 配置 LAN 子网和地址池。WAN 可使用静态配置，或[通过 DHCP 获取地址、网关和 DNS 服务器](docs/control-plane.md#wan-leases)。WAN 租约到期后仍能通过有线局域网管理设备。
- **[首次设置](docs/testing.md#first-setup)（虚拟路由器）** 使用设置卡核对设备证书后可离线访问 HTTPS 管理页。仅限可信局域网，能访问管理页的人无需登录即可修改设置。试用新的 LAN 地址后，重新连接并确认保存。超时未确认，设备会自动恢复原地址。
- **[故障诊断](docs/firmware.md#diagnose-a-router-and-regain-access)（虚拟路由器）** 查看上行链路、DNS、服务和存储的检查结果与采样时间。在已安装系统的设备上确认重启，等待管理页验证设备重新上线。
- **实机验证（规划中）** 在 Banana Pi BPI-R3 上先验证[有线管理](https://github.com/openlepus/openlepus/issues/13)和[系统恢复](https://github.com/openlepus/openlepus/issues/14)，再启用更新。单独验证 [Wi-Fi](https://github.com/openlepus/openlepus/issues/15)，公布[性能和恢复时间](https://github.com/openlepus/openlepus/issues/19)。
- **可视化网络配置（规划中）** 支持在网络拓扑图中编辑 LAN 地址和 DHCP 地址池。变更预演将标示受影响的接口和服务，并评估管理连接中断的风险。

## 参与开发

[贡献指南](CONTRIBUTING.md) · [未关闭的 Issues](https://github.com/openlepus/openlepus/issues) · [系统架构](docs/architecture.md) · [开发指南](docs/development.md)

## 许可证

除另有说明外，OpenLepus 的源代码和文档采用 [Apache License 2.0](LICENSE)。系统镜像中的第三方组件沿用各自的许可证。[EFI 依赖清单](docs/firmware-licenses.md)记录了应用使用的宽松许可证依赖、所选许可选项，以及单独授权的外部固件。
