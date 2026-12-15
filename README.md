<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/brand/logo-white.svg">
    <img src="assets/brand/logo.svg" width="360" alt="OpenLepus">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/openlepus/openlepus/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI on main"></a>
  <a href="https://github.com/openlepus/openlepus/actions/workflows/guest.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/guest.yml/badge.svg?branch=main" alt="ARM64 system tests on main"></a>
  <a href="https://coveralls.io/github/openlepus/openlepus?branch=main"><img src="https://coveralls.io/repos/github/openlepus/openlepus/badge.svg?branch=main" alt="MoonBit line coverage on main"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache_2.0-blue" alt="License: Apache 2.0"></a>
</p>

<p align="center">English · <a href="README_zh_CN.md">简体中文</a></p>

# OpenLepus OS

OpenLepus is a home router operating system. We use MoonBit for the router services and the live Web interface. Our goal is to let you set up, manage and recover your home network using just a browser.

The router keeps the network running independently of the dashboard. For example, if you change the LAN address and can't reconnect to confirm it, the router restores the previous settings when the trial expires. The timer keeps running even if you close the browser or the management service restarts.

## Development status

**Verified in emulation.** The first prototype demonstrated wired forwarding, simulated Wi-Fi, network rollback, system updates and pre-boot recovery in ARM64 QEMU. The lab uses a controlled upstream. Physical hardware and public internet access remain untested. Use the images only with disposable virtual disks. Do not flash them to a router.

**Reading the network overview.** The virtual router shows WAN download and upload rates alongside the gateway address and the age of the last ping. A reply verifies reachability to that next hop only. Internet access remains unverified.

The dashboard lists wired DHCP leases separately from current Wi-Fi associations. A lease can outlast a connection. The wireless summary distinguishes a missing radio, disabled Wi-Fi and an unavailable reading, even with the settings editor closed.

If the [network controller stops responding](docs/control-plane.md#what-the-dashboard-can-verify), the dashboard marks its last readings and disables changes. You can still inspect traffic and device resources while the manager is connected. A fresh snapshot restores the actions the device can accept.

The simulated clients still need to be separated from the router image.

First-time setup, automatic WAN addressing and browser diagnostics follow. On one reference board, we'll verify wired management and recovery before testing Wi-Fi, forwarding performance and long-term stability.

## Try the virtual router

> [!IMPORTANT]
> **Building from source requires [MoonBit nightly](docs/development.md#moonbit-nightly).** Native programs now use LLVM. Install the same compiler and core as CI before building the demo or virtual router.

Follow the [virtual router guide](docs/testing.md) to start the isolated lab and open the dashboard. For a quicker look, the [read-only demo](docs/development.md#read-only-demo) shows your Linux host's uptime and memory. The dashboard and pre-boot Rescue currently offer English and Simplified Chinese. We plan to support more languages, including those written from right to left.

- **Inspect the network.** Tap the traffic plot or use the arrow keys to inspect the last minute. Resume live updates with the button or Escape. Trial timers keep running while the plot is paused. Expand System resources for memory history.
- **Try new settings.** Change the LAN address or Wi-Fi settings. The router restores the previous settings if you don't confirm the change within 30 seconds of activation.
- **Try a firmware update.** Follow the [firmware guide](docs/firmware.md) to install a signed update. If you don't confirm the new system within 90 seconds of boot, the router restarts with the previous version.
- **Recover before Linux starts.** Inspect a virtual disk from the browser even when Linux won't boot. The default U-Boot Rescue image provides read-only diagnostics. A [provisioned image](docs/firmware.md#offline-installation-and-browser-repair) also supports installation and repair.

## Contribute

Start with the [contribution guide](CONTRIBUTING.md) and [open issues](https://github.com/openlepus/openlepus/issues). Each issue describes an outcome and how to verify it.

- [Local development and read-only demo](docs/development.md) · [Virtual router and system tests](docs/testing.md) · [Firmware and recovery](docs/firmware.md)
- [Architecture](docs/architecture.md) · [Device control plane](docs/control-plane.md) · [Reactive Web](docs/reactivity.md) · [Web interface guidelines](docs/interface.md) · [Internationalization and localization](docs/i18n.md)

## License

OpenLepus source code and documentation use the [Apache License 2.0](LICENSE) unless otherwise noted. The U-Boot [media command](platform/uboot/olmedia.c) and the [assembly added by the Rescue patch](platform/uboot/rescue.patch) carry `GPL-2.0+` notices. Third-party components in system images retain their own licenses.
