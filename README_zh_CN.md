<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/brand/logo-white.svg">
    <img src="assets/brand/logo.svg" width="360" alt="OpenLepus">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/openlepus/openlepus/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/ci.yml/badge.svg?branch=main" alt="main 分支的持续集成"></a>
  <a href="https://github.com/openlepus/openlepus/actions/workflows/guest.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/guest.yml/badge.svg?branch=main" alt="main 分支的 ARM64 整机测试"></a>
  <a href="https://coveralls.io/github/openlepus/openlepus?branch=main"><img src="https://coveralls.io/repos/github/openlepus/openlepus/badge.svg?branch=main" alt="main 分支的 MoonBit 行覆盖率"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache_2.0-blue" alt="Apache 2.0 许可证"></a>
</p>

<p align="center"><a href="README.md">English</a> · 简体中文</p>

# OpenLepus OS

OpenLepus 是一款家用路由器操作系统。路由器服务和实时 Web 界面都使用 MoonBit 开发。我们的目标是让你只用浏览器就能完成首次联网、日常管理和故障恢复。

路由器自己负责维持网络运行。比如，更改局域网地址后，如果你连不上新的管理地址，路由器会在确认超时后恢复原设置。即使关闭浏览器或重启管理服务，回退计时也会继续。

## 开发进度

**已完成模拟器验证。** 第一轮原型在 ARM64 QEMU 中跑通了有线转发、模拟 Wi-Fi、网络设置回退、系统升级和启动前救援。实验使用受控上游，尚未验证公网接入和真实硬件。当前镜像仅供虚拟机使用，请勿刷入实体路由器。

**如何看网络概览。** 虚拟路由器首页展示 WAN 实时上下行速率、网关地址和上次 Ping 的时间。网关响应只说明下一跳可达，公网连通性仍未验证。

页面分别列出有线 DHCP 租约和当前关联的 Wi-Fi 设备。设备断开后仍可能保留租约。无需打开设置，就能区分未检测到无线设备、无线网络已停用和暂时无法获取状态。

如果[网络控制器停止响应](docs/control-plane.md#what-the-dashboard-can-verify)，管理页会标明哪些是上次观测的结果，并暂停设置变更。只要管理服务仍在线，你就能继续查看流量和设备资源。控制器恢复后，管理页会根据最新快照重新启用设备允许的操作。

接下来还需要把模拟客户端从路由器镜像中分离出来。

后续将完善首次设置、自动获取上网地址和 Web 诊断。真机到位后，先在一款参考设备上验证有线管理和系统恢复，再逐项验证无线连接、转发性能和长期稳定性。

## 体验虚拟路由器

> [!IMPORTANT]
> **从源码构建需要 [MoonBit nightly](docs/development.md#moonbit-nightly)。** 原生程序已改用 LLVM 后端。构建演示或虚拟路由器前，请安装与 CI 版本一致的编译器和标准库。

按照[虚拟路由器指南](docs/testing.md)启动隔离实验环境，在浏览器中打开管理页。想快速体验界面，也可以运行[只读演示](docs/development.md#read-only-demo)，查看 Linux 主机的运行时间和内存用量。管理页和启动前救援页目前提供简体中文和英文。后续计划支持更多语言，包括从右到左书写的语言。

- **查看网络**　轻触流量曲线或按方向键，查看最近一分钟的采样。选择“继续实时”或按 Esc 返回最新读数。暂停看图时试用倒计时仍会继续。展开“系统资源”可以查看内存趋势。
- **试用设置**　更改局域网地址或 Wi-Fi 设置。新设置生效后，若 30 秒内未确认，路由器会自动恢复原设置。
- **试用固件**　按[固件指南](docs/firmware.md)安装签名更新。新系统启动后，若 90 秒内未确认，路由器会重启并回到原版本。
- **启动前救援**　即使 Linux 无法启动，也能在浏览器中检查虚拟磁盘。默认的 U-Boot 救援镜像只提供诊断，[为目标设备构建的可写镜像](docs/firmware.md#offline-installation-and-browser-repair)还支持安装和修复系统。

## 参与开发

请先阅读[贡献指南](CONTRIBUTING.md)和[待处理的 Issue](https://github.com/openlepus/openlepus/issues)。每个 Issue 都说明了预期结果和验证方法。

- [本地开发与只读演示](docs/development.md) · [虚拟路由器与整机测试](docs/testing.md) · [固件与恢复](docs/firmware.md)
- [系统架构](docs/architecture.md) · [设备控制面](docs/control-plane.md) · [响应式 Web](docs/reactivity.md) · [Web 界面设计规范](docs/interface.md) · [国际化与本地化](docs/i18n.md)

## 许可证

除另有说明外，OpenLepus 的源代码和文档采用 [Apache License 2.0](LICENSE)。U-Boot 的[介质检查命令](platform/uboot/olmedia.c)和 [Rescue 补丁新增的汇编代码](platform/uboot/rescue.patch)均标有 `GPL-2.0+`。系统镜像中的第三方组件沿用各自的许可证。
