<p align="center">
  <img src="assets/brand/logo.svg" width="360" alt="OpenLepus">
</p>

<p align="center">
  <a href="https://github.com/openlepus/openlepus/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI on main"></a>
  <a href="https://github.com/openlepus/openlepus/actions/workflows/guest.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/guest.yml/badge.svg?branch=main" alt="ARM64 system tests on main"></a>
  <a href="https://coveralls.io/github/openlepus/openlepus?branch=main"><img src="https://coveralls.io/repos/github/openlepus/openlepus/badge.svg?branch=main" alt="Line coverage on main"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache_2.0-blue" alt="License: Apache 2.0"></a>
</p>

<p align="center">English · <a href="README_zh_CN.md">简体中文</a></p>

# OpenLepus OS

OpenLepus is an open-source operating system for home routers that you manage from a browser. With the U-Boot image, you can open **[Web Rescue](#web-rescue)** for diagnostics and recovery even if Linux cannot boot.

The hardware pilot will use a new development board with blank storage for the first installation. The OpenLepus DHCP server restores its own leases after a restart. Upgrades from earlier deployments and lease imports from other DHCP servers are outside the pilot.

> [!WARNING]
> **The prototype has only been verified on a virtual ARM64 router.** The lab uses a controlled upstream and simulated Wi-Fi. Physical hardware and public internet access remain untested. Use disposable virtual disks only. Do not flash a physical router.

## Run the prototype

[Set up the build environment](docs/development.md#toolchain) on an x86-64 Linux host. Both the dashboard and the recovery page require JavaScript and a browser that supports WebAssembly garbage collection (Wasm GC) and the `js-string` builtins.

- [Read-only demo](docs/development.md#read-only-demo) shows only host uptime and memory use.
- [BPI-R3 emulation](docs/testing.md#build-the-bpi-r3-emulator) boots a virtual microSD card through MT7986 firmware and tests wired management, DHCP and DNS through the MT7531 switch.
- [Wired device](docs/testing.md#wired-device) boots a single virtual router without an upstream or simulated Wi-Fi. Open the local dashboard over HTTPS and try a settings change.
- [Three-guest lab](docs/testing.md#open-a-session) adds a controlled upstream, a DHCP client and simulated Wi-Fi. Monitor traffic and verify automatic rollback on timeout.
- [Firmware and recovery tests](docs/firmware.md#reproduce-the-tests) exercise Web Rescue, signed updates and boot fallback. Access the HTTP recovery page only on the isolated virtual network.

<!--
## Live network overview

![The WAN chart pauses on a past sample while the confirmation countdown and uptime keep updating, then returns to live traffic.](assets/demo/dashboard-en.gif)

Each [dashboard component](docs/reactivity.md) updates independently. While the WAN chart shows a past sample, the configuration countdown and device uptime keep advancing. **Resume live** reveals the samples received during the pause.

*Recorded with simulated network data.*
-->

## Runtime environments

![OpenLepus target architecture. A browser connects to the Linux dashboard or pre-boot UEFI Web Rescue. In Linux, the control plane and network services share one executable. PID 1 supervises each process separately. The Linux kernel and firmware run on virtual ARM64 hardware.](docs/diagrams/architecture-en.svg)

### Linux services

The [target Linux layout](docs/architecture.md#runtime-boundaries) uses **one multi-call binary** for two layers. A role argument selects the process to start. For example, `/sbin/lepus network` starts the network controller and `/sbin/lepus manager` starts the Web manager.

- **Control plane** — The Web manager serves the dashboard and handles updates. The network controller applies settings, coordinates services and owns rollback deadlines.
- **Network services** — The DHCPv4 server leases LAN addresses. The DNS forwarder answers local queries and sends other requests upstream. Wireless builds can include access point (AP) and station (STA) roles.

In the target layout, a separate `/init` (PID 1) supervises all four processes directly. The [ARM64 supervision tests](docs/service-management.md#plan-d-experiment) use simulated DHCP and DNS workers. In the [multi-call tests with real services](docs/service-management.md#shared-service-executable-with-real-lan-dhcp), the network controller supervises both workers. Restarting the Web manager leaves packet forwarding active and the controller's rollback deadline unchanged.

The [standalone wired image](docs/testing.md#standalone-wired-image) packages four separate executables. It starts the OpenLepus DHCPv4 server and DNS forwarder from first boot. The WAN client uses BusyBox `udhcpc` in DHCP mode. The [comparison lab](docs/service-providers.md) keeps dnsmasq as a reference. The standalone image has no dnsmasq fallback.

### Web Rescue

U-Boot embeds Web Rescue as a UEFI application. It runs its own HTTP server before Linux starts, so you can open the recovery page even without a system disk. The separate [EFI loader](docs/firmware.md#efi-recovery) uses Linux slot R for recovery.

The default Web Rescue build provides **read-only diagnostics** for missing or unreadable system disks and interrupted installations. With [recovery firmware](docs/firmware.md#offline-installation-and-browser-repair) provisioned for the device, you can also enter the device’s authorization code and upload a signed system package.

- **Install OpenLepus** on a supported blank disk. If installation is interrupted, you can resume it with the same package.
- **Repair OpenLepus.** Web Rescue writes the image to the inactive system slot, preserving the device identity and settings.

### Device control plane

The [control plane](docs/control-plane.md) runs on the router. It applies configuration changes, coordinates network services and publishes [device state](libs/model/protocol.mbt) to the dashboard. It continually compares desired and observed state, repairs confirmed faults and rolls back changes that go unconfirmed by their deadline.

## Isomorphic design

OpenLepus separates data models and business rules from platform interfaces so that the browser, Linux services and UEFI applications can share the same implementation.

**Network configuration validation** — The browser and the device control plane share a [configuration model and validation rules](libs/model/settings.mbt). The browser flags a proposed LAN address within the DHCP pool before submission. Before applying the configuration, the control plane repeats the validation and checks the address against current DHCP leases.

**System updates and recovery** — On the U-Boot path, the browser, Linux updater and Web Rescue share an [`.olup` parser](libs/model/rescue/stream.mbt). The browser displays the version. The device verifies the signed manifest, then checks and writes each block. On the EFI loader path, Linux verifies the entire `.olst` package before writing.

**Configuration dry runs (planned)** — The browser and control plane will use the same rules to plan configuration changes. The browser will compute the plan locally from a draft and a snapshot of device state, leaving the router unchanged. For a LAN address change, the plan will list the new management address and any services that may require a restart. On submission, the control plane will recompute the plan against the latest device state.

## Roadmap

- **[Network overview](https://github.com/openlepus/openlepus/issues/5) (virtual router)** — Inspect WAN rates, gateway replies and client observations on phones and desktops. The dashboard flags stale readings and keeps trial deadlines visible while you inspect past traffic.
- **[IPv4 settings](docs/control-plane.md#wired-ipv4-changes) (virtual router)** — Choose a LAN subnet and address pool. Use a static WAN or [obtain the address, gateway and DNS server via DHCP](docs/control-plane.md#wan-leases). Local management stays available when the WAN lease expires.
- **[First setup](docs/testing.md#first-setup) (virtual router)** — Use the device’s private card to sign in locally without an Internet connection. Try a new LAN address and reconnect to confirm it. If the trial expires, the previous address returns.
- **[Diagnostics](docs/firmware.md#diagnose-a-router-and-regain-access) (virtual router)** — Check the age and result of uplink, DNS, service and storage observations. On an installed system, confirm a restart and watch the dashboard reconnect after boot.
- **Hardware pilot (planned)** — Verify [wired management](https://github.com/openlepus/openlepus/issues/13) and [recovery](https://github.com/openlepus/openlepus/issues/14) on one reference device before enabling updates. Test [Wi-Fi](https://github.com/openlepus/openlepus/issues/15) separately and publish [performance metrics and recovery times](https://github.com/openlepus/openlepus/issues/19).
- **Visual network configuration (planned)** — Support editing the LAN address and DHCP pool in the topology view. A dry run will identify affected interfaces and services and assess the risk of losing management access.

## Contribute

[Contribution guide](CONTRIBUTING.md) · [Open issues](https://github.com/openlepus/openlepus/issues) · [Architecture](docs/architecture.md) · [Development guide](docs/development.md)

## License

OpenLepus source code and documentation use the [Apache License 2.0](LICENSE) unless otherwise noted. The [firmware media command](platform/uboot/olmedia.c) and the [assembly added by the Rescue patch](platform/uboot/rescue.patch) carry `GPL-2.0+` notices. The [experimental Linux filesystem](platform/linux/lepusfs/) uses `GPL-2.0-only`. Third-party components in system images retain their own licenses.
