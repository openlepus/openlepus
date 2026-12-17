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

OpenLepus 是一款通过浏览器管理的开源家用路由器操作系统。使用 U-Boot 镜像时，即使 Linux 无法启动，仍可访问 **[Web Rescue](#web-rescue)** 诊断与恢复页面。

实机验证计划使用新购开发板，在空白存储介质上首次烧录 OpenLepus。OpenLepus 的 DHCP 服务会在重启后恢复自身保存的租约。此次验证不涉及存量设备升级或从其他 DHCP 服务导入租约。

> [!WARNING]
> **原型仅在 ARM64 虚拟路由器上验证。** 实验使用受控上游和模拟 Wi-Fi，尚未验证实机和公网接入。请仅使用可丢弃的虚拟磁盘，切勿刷入实体路由器。

## 运行原型

在 x86-64 Linux 主机上[准备构建环境](docs/development.md#toolchain)。访问管理页和救援页需启用 JavaScript，浏览器还需支持 WebAssembly 垃圾回收（Wasm GC）和 `js-string` 内置函数。

- [只读演示](docs/development.md#read-only-demo)仅显示主机运行时间和内存用量。
- [BPI-R3 模拟器](docs/testing.md#build-the-bpi-r3-emulator)通过 MT7986 启动固件从虚拟 microSD（TF）卡启动系统，经 MT7531 交换机验证有线管理、DHCP 和 DNS。
- [纯有线设备](docs/testing.md#wired-device)仅启动一台虚拟路由器，无需上游或模拟 Wi-Fi。可通过 HTTPS 登录本地管理页并试用新配置。
- [三虚拟机实验环境](docs/testing.md#open-a-session)提供受控上游、DHCP 客户端和模拟 Wi-Fi，可查看流量并验证超时回退。
- [固件与救援测试](docs/firmware.md#reproduce-the-tests)验证 Web Rescue、签名更新和启动回退。救援页使用 HTTP，仅限在隔离的虚拟网络中访问。

<!--
## 实时网络概览

![WAN 流量图暂停在历史采样点时，配置确认倒计时和设备运行时间继续更新，随后图表恢复实时显示。](assets/demo/dashboard-zh-CN.gif)

[管理页的各个组件](docs/reactivity.md)独立更新。回看 WAN 历史流量时，配置确认倒计时和设备运行时间继续更新。选择“继续实时”后，图表会补上暂停期间收到的采样。

*使用模拟网络数据录制。*
-->

## 运行环境

![OpenLepus 目标架构。浏览器可访问 Linux 管理页或启动前的 UEFI Web Rescue。Linux 用户态的控制面和网络服务层共用一个可执行文件，由 PID 1 分别监督各进程。底层为 Linux 内核、启动固件和 ARM64 虚拟硬件。](docs/diagrams/architecture-zh-CN.svg)

### Linux 用户态服务

Linux 用户态服务的[目标架构](docs/architecture.md#runtime-boundaries)采用 **multi-call binary**。控制面和网络服务层共用一个可执行文件，启动参数决定进程的角色。例如，`/sbin/lepus network` 启动网络控制器，`/sbin/lepus manager` 启动 Web 管理服务。

- **路由器控制面**　Web 管理服务提供管理页并处理系统更新。网络控制器负责应用配置、协调服务和管理回退期限。
- **网络服务层**　DHCPv4 服务器向局域网客户端分配地址。DNS 转发器解析本地域名，将其他查询发往上游。支持 Wi-Fi 的镜像还可按需编入接入点（AP）和无线站点（STA）角色。

在目标架构中，独立的 `/init`（PID 1）直接监督这四个进程。当前的 [ARM64 进程监督实验](docs/service-management.md#plan-d-experiment)使用模拟的 DHCP 和 DNS 进程。在[运行真实服务的 multi-call binary 实验](docs/service-management.md#shared-service-executable-with-real-lan-dhcp)中，这两个进程由网络控制器监督。重启 Web 管理服务时，网络转发继续运行，控制器也会按原定期限回退未经确认的配置。

[独立有线镜像](docs/testing.md#standalone-wired-image)把四个服务分别打包为独立的可执行文件。首次启动时，OpenLepus 就会运行自研的 DHCPv4 服务器和 DNS Forwarder。WAN 使用 DHCP 时由 BusyBox `udhcpc` 获取地址。[对照实验](docs/service-providers.md)保留 dnsmasq 作为参考，独立镜像中没有 dnsmasq 回退路径。

### Web Rescue

Web Rescue 是 U-Boot 固件内置的 UEFI 应用，在 Linux 启动前独立提供 HTTP 服务。即使设备没有系统盘，也能通过浏览器访问救援页面。另一条启动路径使用 [EFI 加载器](docs/firmware.md#efi-recovery)，需要恢复时从 R 槽启动 Linux 恢复系统。

默认的 Web Rescue 仅提供**只读诊断**，可识别系统盘缺失、读取失败或安装中断等情况。若已为设备配置[救援固件](docs/firmware.md#offline-installation-and-browser-repair)，还可凭设备授权码上传已签名的系统包。

- **系统安装**　在受支持的空白磁盘上安装 OpenLepus。若安装中断，可使用同一份系统包继续安装。
- **系统恢复**　将镜像写入备用系统槽，保留设备标识和原有设置。

### 设备控制面

[控制面](docs/control-plane.md)运行在路由器上，负责应用配置、协调网络服务，并向管理页发布[设备状态](libs/model/protocol.mbt)。它持续比对期望状态与实际状态，按需恢复异常服务，并自动回退未在期限内确认的变更。

## 同构设计

OpenLepus 将数据模型和业务规则与平台接口分离，供浏览器、Linux 服务和 UEFI 应用复用。

**网络配置校验**　浏览器与设备控制面共用[配置模型和校验规则](libs/model/settings.mbt)。浏览器在提交前检测 LAN 地址与 DHCP 地址池的冲突。控制面在应用配置前执行相同的校验，并检查现有 DHCP 租约是否已占用该地址。

**系统更新与救援**　使用 U-Boot 时，浏览器、Linux 更新服务和 Web Rescue 共用 [`.olup` 系统包解析器](libs/model/rescue/stream.mbt)。浏览器展示版本信息，设备验证清单签名后逐块校验并写入镜像。使用 EFI 加载器时，Linux 先验证完整的 `.olst` 系统包再写入。

**配置变更预演（规划中）**　浏览器与控制面将按相同规则生成变更计划。浏览器依据配置草稿和设备状态快照在本地预演，不修改设备配置。对于 LAN 地址变更，预演结果包括新的管理地址和可能需要重启的服务。控制面收到配置后，依据设备的最新状态重新计算变更计划。

## 路线图

- **[网络概览](https://github.com/openlepus/openlepus/issues/5)（虚拟路由器）** 在手机和桌面端查看 WAN 速率、网关响应和客户端观测记录。管理页会标记过期数据，查看历史流量时仍可看到配置试用倒计时。
- **[IPv4 设置](docs/control-plane.md#wired-ipv4-changes)（虚拟路由器）** 配置 LAN 子网和地址池。WAN 可使用静态配置，或[通过 DHCP 获取地址、网关和 DNS 服务器](docs/control-plane.md#wan-leases)。WAN 租约到期后仍能通过有线局域网管理设备。
- **[首次设置](docs/testing.md#first-setup)（虚拟路由器）** 使用随设备提供的设置卡在本地登录，无需连接互联网。试用新的 LAN 地址后，重新连接并确认保存。超时未确认，设备会自动恢复原地址。
- **[故障诊断](docs/firmware.md#diagnose-a-router-and-regain-access)（虚拟路由器）** 查看上行链路、DNS、服务和存储的检查结果与采样时间。在已安装系统的设备上确认重启，等待管理页验证设备重新上线。
- **实机验证（规划中）** 在一款参考设备上先验证[有线管理](https://github.com/openlepus/openlepus/issues/13)和[系统恢复](https://github.com/openlepus/openlepus/issues/14)，再启用更新。单独验证 [Wi-Fi](https://github.com/openlepus/openlepus/issues/15)，公布[性能和恢复时间](https://github.com/openlepus/openlepus/issues/19)。
- **可视化网络配置（规划中）** 支持在网络拓扑图中编辑 LAN 地址和 DHCP 地址池。变更预演将标示受影响的接口和服务，并评估管理连接中断的风险。

## 参与开发

[贡献指南](CONTRIBUTING.md) · [未关闭的 Issues](https://github.com/openlepus/openlepus/issues) · [系统架构](docs/architecture.md) · [开发指南](docs/development.md)

## 许可证

除另有说明外，OpenLepus 的源代码和文档采用 [Apache License 2.0](LICENSE)。[固件介质检查命令](platform/uboot/olmedia.c)和 [Rescue 补丁新增的汇编代码](platform/uboot/rescue.patch)均标有 `GPL-2.0+`。[实验性 Linux 文件系统](platform/linux/lepusfs/)采用 `GPL-2.0-only`。系统镜像中的第三方组件沿用各自的许可证。
