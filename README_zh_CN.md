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

**v0.0.1 正在准备发布**，目标设备为 Banana Pi BPI-R3，使用全新 TF 卡启动 Linux。首版聚焦有线 IPv4 路由。

[首次使用与恢复](docs/getting-started_zh_CN.md) · [平台与限制](docs/platforms.md) · [发布验收](docs/first-release.md)

> [!WARNING]
> 有线版管理界面无需登录，任何能访问页面的人都能管理路由器。请使用隔离的可信局域网，并通过可信串口核对证书指纹。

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

管理界面和设备共享类型定义与校验规则。Linux 和 FreeBSD 复用 DHCP、DNS、HTTP 和管理服务代码。Web Rescue 仅在 UEFI 或 U-Boot 救援模式下运行。正常启动和日常 Web 管理都无需 Web Rescue。

![应用服务和平台无关的协议核心位于 I/O 适配层之上。FreeBSD 和 Zephyr RTOS 为实验性平台。](docs/diagrams/architecture-zh-CN.svg)

Sans-I/O 协议处理报文、事件和时间，平台适配器负责 I/O。构建时按目标平台选择启用的服务。FreeBSD 和 Zephyr RTOS 用于验证跨平台复用能力。

[了解架构](docs/architecture.md) · [比较平台能力](docs/platforms.md)

## 设计问答

### 已有成熟的 DHCP、DNS 和 HTTP 服务，为什么还要自己开发？

许多现成服务依赖操作系统提供的套接字、文件和进程。Linux 尚未启动时，Web Rescue 就需要响应 HTTP 请求。在 UEFI 下，它还可以给直连电脑分配地址并解析 `rescue.test`。OpenLepus 把协议决策与 I/O 分开，既能在固件中复用协议逻辑，也能把同一个救援服务编译到 UEFI 和 U-Boot。传输层仍然复用 lwIP 等现有库。

### 为什么原生程序选择 LLVM？

MoonBit 通过 LLVM 直接生成目标文件。[ARM64 工具链](tools/driver.mbtx)用 LLD 将 Linux 服务链接成一个多入口可执行文件（multi-call binary）。各服务独立运行，进程之间可以共享只读代码页。链接时还可以把同一服务经常用到的函数排在一起，让它运行时需要访问的代码集中在更少的内存页上。

早期 ARM64 QEMU 实验保留了独立的 PID 1，让四个服务共用一个可执行文件，其中两个服务是测试用程序。在单核虚拟机上，每种布局冷启动十次，五个进程按比例分摊共享内存后的合计占用（PSS）中位数从 3,804 KiB 降至 2,588 KiB，约降 32%。这项实验衡量的是共享可执行文件的收益。[当前构建](tools/build.mbtx)尚未按服务指定符号顺序。

## 参与开发

可以在 Linux 上[体验只读管理界面](docs/development.md#read-only-demo)，或在 [QEMU 中测试路由器](docs/testing.md)。浏览器需要支持 JavaScript、Wasm GC 和 `js-string` 内建函数。

[贡献指南](CONTRIBUTING.md) · [开放议题](https://github.com/openlepus/openlepus/issues)

## 许可证

除另有说明外，代码和文档采用 [Apache 2.0 许可证](LICENSE)。镜像内第三方组件的许可证见[固件声明](docs/firmware-licenses.md)。
