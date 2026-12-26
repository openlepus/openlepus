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

OpenLepus is an open-source home router OS written in MoonBit. Connect over Ethernet to manage the router from a local Web dashboard, even without Internet access or a synchronized clock.

**v0.0.1 is in preparation** for the Banana Pi BPI-R3 booting Linux from a fresh TF card. The first release focuses on wired IPv4 routing.

[First use and recovery](docs/getting-started.md) · [Platforms and limits](docs/platforms.md) · [Release checks](docs/first-release.md)

> [!WARNING]
> The wired target has no Web login. Anyone who can reach the dashboard can administer the router. Use an isolated, trusted LAN and verify the certificate fingerprint over a trusted serial connection.

## What the router does

- Assign LAN addresses with DHCPv4 and resolve local lease names even when the WAN is down.
- Obtain WAN settings via DHCP or use a static address. Forward DNS queries upstream and route IPv4 traffic with NAT.
- Try a LAN change and reconnect to confirm it. The router restores the previous settings if the trial expires, even with the dashboard closed.
- Restart with confirmed settings and eligible leases, or reset the network while keeping the device identity.

<details>
<summary>Watch the dashboard during a WAN outage (14 seconds, simulated data)</summary>

![LAN leases remain visible while the upstream fails and recovers.](assets/demo/dashboard-en.gif)

</details>

## Architecture

The dashboard and device share typed models and validation. Linux and FreeBSD reuse application code for DHCP, DNS, HTTP and management. Web Rescue runs only in UEFI or U-Boot recovery mode. Normal startup and dashboard access are independent of it.

![Shared services and platform-independent protocols above I/O adapters. FreeBSD and Zephyr RTOS are experimental.](docs/diagrams/architecture-en.svg)

Sans-I/O protocols process packets, events and time. Platform adapters supply the I/O. Each build selects the services its target can run. FreeBSD and Zephyr RTOS are experiments in portability.

[Explore the architecture](docs/architecture.md) · [Compare platform capabilities](docs/platforms.md)

## Design FAQ

### Why build DHCP, DNS and HTTP services?

Many existing daemons expect a running OS with sockets, files and processes. Web Rescue needs to answer HTTP requests before Linux starts. UEFI can also give a directly connected computer an address and resolve `rescue.test`. OpenLepus can reuse protocol decisions with firmware I/O, and builds the same Rescue server for UEFI and U-Boot. It still uses libraries such as lwIP for transport.

### Why do Linux services share a multi-call binary?

Several services use the same MoonBit runtime, libraries and dependencies. Linking each service statically into a separate file duplicates common code. Linux normally caches those copies separately, even when the bytes match.

A [multi-call binary](docs/service-management.md) lets several command names point to the same executable. Each service runs in its own process. Linux can map the same read-only code pages into all of them. Each process still needs its own stack, heap and page tables.

In an [early ARM64 QEMU experiment](https://github.com/openlepus/openlepus/pull/511), four services shared one executable while PID 1 stayed separate. Two services were test workers. Over ten boots per layout, median total proportional set size (PSS) for all five processes fell from **3,804 to 2,588 KiB (32%)**. PSS divides the cost of shared resident pages among the processes mapping them.

### Why use LLVM to group functions in that binary?

The combined executable is larger than a typical individual service. When a process touches a code page without a present page-table entry, a page fault lets Linux map it on demand. If a service uses functions scattered throughout the file, it can touch many pages. Placing related functions together lets each page cover more useful work. On disk, read-ahead can bring nearby code into memory before the next access. It can also fetch unused pages.

MoonBit’s LLVM backend can emit assembly with function symbols. An [experimental ARM64 build](https://github.com/openlepus/openlepus/pull/514) groups functions by service before linking and can place functions used during startup together. Stripping the symbol table preserves this layout.

Over 12 QEMU boots per layout with initramfs, median total PSS for six services was **8,298 KiB** by default, **8,237 KiB** with service grouping and **6,573 KiB** with startup grouping added. Median minor faults fell from 1,748 to 1,667. The whole file remained in RAM. System-wide available memory barely changed.

On SquashFS, the device matters. With the virtual SD card’s default 128 KiB read-ahead, grouping service and startup code reduced median reads from **1,857 to 1,202 KiB**. With 8 MiB read-ahead on a virtio disk, both layouts filled the file cache with the entire executable and reads did not decrease.

## Development

Try the [read-only dashboard](docs/development.md#read-only-demo) on Linux or [test the router in QEMU](docs/testing.md). The dashboard needs JavaScript, Wasm GC and the `js-string` builtins.

[Contributing](CONTRIBUTING.md) · [Open issues](https://github.com/openlepus/openlepus/issues)

## License

Code and documentation use [Apache 2.0](LICENSE) unless otherwise noted. See the [third-party firmware notices](docs/firmware-licenses.md) for image components.
