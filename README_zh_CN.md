<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/brand/logo-white.svg">
    <img src="assets/brand/logo.svg" width="360" alt="OpenLepus">
  </picture>
</p>

<p align="center"><a href="README.md">English</a> · 简体中文</p>

# OpenLepus OS

OpenLepus 是一套可在本地管理的家庭路由器操作系统。通过局域网内的浏览器，你可以查看接入设备、试用新的网络设置，也可以在系统无法启动时进行修复。即使外网中断，管理界面仍然可用。

**当前状态**　参考系统运行在 ARM64 QEMU 虚拟机中，使用模拟无线设备和受控上游。尚未验证真实路由器、无线性能和公网接入。请只使用可随时丢弃的虚拟磁盘。

## 体验看板

在 x86-64 Linux 上准备好[开发工具和依赖](docs/development.md)，从仓库根目录运行以下命令。

```sh
tools/demo.sh
```

在 Chrome 中打开 [127.0.0.1:8787](http://127.0.0.1:8787/)。只读演示会显示当前 Linux 主机的内存和运行时间，不会修改网络配置。设置 `OPENLEPUS_PORT=0` 可自动选择空闲端口，访问启动时打印的网址即可。

## 运行虚拟路由器

[隔离实验环境](docs/testing.md)包含路由器、客户端和上游三台虚拟机，可以验证本机只读演示未提供的功能。

- **本地管理**　通过 HTTPS 实时查看地址、流量、DHCP 租约、无线关联设备和系统升级进度，支持简体中文和英文切换。
- **网络设置**　有线和 Wi-Fi 设置可试用 30 秒。若修改后无法连接并确认，路由器会恢复原设置。
- **系统升级**　将签名升级包分块写入非活动槽。试启动后 90 秒内未确认，系统会重启回退。
- **恢复出厂设置**　还原有线和 Wi-Fi 默认设置，保留设备身份和两个系统槽。[U-Boot 直接启动镜像](docs/firmware.md#boot-and-update-rules)还会保留 `/data` 中的文件。
- **启动前救援**　即使 Linux 无法启动，也可以通过固件页面检查、安装或修复虚拟系统，实时查看磁盘检查结果和安装进度。

## 项目文档

[系统架构](docs/architecture.md) · [设备控制面](docs/control-plane.md) · [实时界面开发](docs/reactivity.md) · [本地开发](docs/development.md) · [整机测试](docs/testing.md) · [固件与恢复](docs/firmware.md) · [国际化](docs/i18n.md) · [参与贡献](CONTRIBUTING.md)
