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

## Browser installation showcase

The BPI-R3 QEMU showcase starts Web Rescue before Linux. The validation
image boots from a fresh TF card. Firmware with built-in Rescue can offer
the same entry point without a separate boot card. Physical acceptance
of this image is pending.

1. Start the isolated QEMU lab using the walkthrough below. It starts Chrome with both device certificates trusted and the WAN disconnected.
2. Open [Web Rescue](https://rescue.local). Select the signed package and check the BPI-R3 SD target and version. Check the box to confirm the disk write, then select **Install and restart**.
3. Follow the write and verification progress. Keep the cable connected while the computer renews its lease. The browser opens the [router dashboard](https://router.local) when it becomes reachable.

Both `.local` names resolve via mDNS on the wired LAN. Rescue assigns the client an address over DHCPv4 and serves the installer over HTTPS. Linux advertises `router.local` and also provides ordinary DNS.

[QEMU walkthrough for people and agents](docs/showcase.md) · [Compact SD layout and recovery](docs/bpi-r3-hardware.md#compact-sd)

![QEMU recording with shorter waits showing package selection, write confirmation, restart and the router dashboard](assets/demo/rescue-en.gif)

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

The Linux router runs network services in separate processes. Web Rescue and the [ESP32-C2 smart plug](platform/rtos/) each run their services in an event loop. Web Rescue runs only in UEFI or U-Boot recovery mode.

![The router, Web Rescue and IoT smart plug run their own network services and share a portable MoonBit core.](docs/diagrams/architecture-en.svg)

> **Just for fun, we turned the smart plug into a Wi-Fi router.** It performed surprisingly well. In [hardware tests](platform/rtos/trial.md#comparing-intermediate-queue-limits), a computer connected through the plug reached median HTTPS rates of 3.73 Mbit/s down and 3.01 Mbit/s up, including connection setup.

<details>
<summary>Chips, hardware and firmware on the two test devices</summary>

| Component | [Banana Pi BPI-R3](https://docs.banana-pi.org/en/BPI-R3/BananaPi_BPI-R3) router board | HYDIZI HY-ZGCZ008 metering smart plug (batch 27) |
| --- | --- | --- |
| Photo | ![Banana Pi BPI-R3 router board](assets/hardware/bpi-r3.webp) | ![HYDIZI HY-ZGCZ008 smart plug](assets/hardware/hy-zgcz008.webp) |
| SoC | MediaTek MT7986 (Filogic 830), four Arm Cortex-A53 cores up to 2 GHz | Espressif [ESP32-C2](https://documentation.espressif.com/esp8684_datasheet_en.pdf) rev. 2.0, single 32-bit RISC-V core at 120 MHz, 26 MHz crystal |
| Memory | 2 GB DDR4 | 272 KB SRAM including 16 KB for cache |
| Storage | 8 GB eMMC, 128 MB SPI NAND, microSD slot | 4 MiB flash, reported flash ID `1640C8` |
| Networking and peripherals | MT7531A switch, five Gigabit Ethernet ports, two 2.5 GbE SFP ports, dual-band Wi-Fi 6 | 2.4 GHz Wi-Fi, relay on GPIO6, BL0942 power meter on UART1 |
| OpenLepus hardware tests | Linux booted from microSD with one wired WAN port and four bridged LAN ports | ESP-IDF v5.5.5 / FreeRTOS with Wi-Fi station, setup AP, simultaneous AP and station, power control and metering |

The hardware specifications include onboard Wi-Fi and SFP, which the [wired BPI-R3 tests](docs/bpi-r3-hardware.md) did not exercise.

The plug shipped with a custom Chinese build of Tasmota 15.5.0. We later flashed a custom Tasmota 16.1.0 build with a flash fast-read fix. The [OpenLepus trials](platform/rtos/trial.md) kept the 832 KiB Safeboot recovery partition and ran in the 2,880 KiB application slot. The filesystem occupies another 320 KiB. We restored the saved firmware after testing and verified it against the backups.

</details>

Sans-I/O protocols process packets, events and time. Platform adapters handle I/O. In setup mode, the FreeRTOS plug uses the same DHCPv4 and DNS rules as the router.

[Explore the architecture](docs/architecture.md) · [Compare platform capabilities](docs/platforms.md)

## Design FAQ

### Why build DHCP, DNS, mDNS and HTTP services?

Many existing daemons expect a running OS with sockets, files and processes. Web Rescue needs to answer HTTP requests before Linux starts. UEFI can also give a directly connected computer an address and advertise `rescue.local` over mDNS. OpenLepus can reuse protocol decisions with firmware I/O, and builds the same Rescue server for UEFI and U-Boot. It still uses libraries such as lwIP for transport.

### Why keep DHCP in Web Rescue when mDNS is available?

mDNS resolves `rescue.local`. A short DHCP lease gives the connected computer an IPv4 address without relying on its support for automatic link-local addressing. In the Compact SD showcase, Rescue leaves the default gateway and DNS server unset. The installed router provides both.

### Why do Linux services share a multi-call binary?

Several services use the same MoonBit runtime, libraries and dependencies. Linking each service statically into a separate file duplicates common code. Linux normally caches those copies separately, even when the bytes match.

A [multi-call binary](docs/architecture.md#linux-processes) lets several command names point to the same executable. Each service runs in its own process. Linux can map the same read-only code pages into all of them. Each process still needs its own stack, heap and page tables.

In an [early ARM64 QEMU experiment](https://github.com/openlepus/openlepus/pull/511), four services shared one executable while PID 1 stayed separate. Two services were test workers. Over ten boots per layout, median total proportional set size (PSS) for all five processes fell from **3,804 to 2,588 KiB (32%)**. PSS divides the cost of shared resident pages among the processes mapping them.

### Why group functions in the multi-call binary?

Each service uses only part of the executable. Linux maps code pages on demand, but scattered functions can make a short startup path touch many pages. Read-ahead may fetch nearby code before it runs or bring in pages the service never uses.

Local ARM64 device and guest builds group functions by service using LLVM and LLD. [Release builds](https://github.com/openlepus/openlepus/pull/527) also sample startup in QEMU and relink the same object to keep each service’s startup code together. Replaying the saved `startup.profile` with identical inputs reproduces the layout. A fresh sample can vary with scheduling.

Development, test and release images use read-only SquashFS roots. Linux loads executable pages on demand. On [BPI-R3](docs/bpi-r3-hardware.md#compact-sd), U-Boot first reads the compressed root in full to verify it. Code placement can reduce Linux reads during startup, but the firmware still verifies the same number of bytes for a given image.

### Why refresh the startup profile?

A small change can renumber compiler-generated symbols. After we renamed a function and added an asynchronous startup diagnostic, 548 of 1,416 names on the old list no longer matched. In an independent boot, the old list covered 61.0% of observed startup functions. Resampling covered 99.9%.

We [compared layouts](https://github.com/openlepus/openlepus/pull/511) on that modified build in ARM64 QEMU. The complete SquashFS root used 128 KiB Zstd blocks. Linux kept its default 128 KiB read-ahead on the emulated SD card. Medians cover six cold boots per layout and exclude firmware verification.

| Metric | Old list | Fresh sample |
| --- | ---: | ---: |
| Six services’ combined startup PSS | 8,009 KiB | 6,631 KiB |
| SD reads at startup | 3,430 KiB | 2,786 KiB |
| Root mount start to service readiness | 2,092 ms | 1,955 ms |
| First Web navigation to live status | 723 ms | 845 ms |
| Cumulative SD reads after first visit | 3,548 KiB | 3,487 KiB |
| Compressed root image | 3,492 KiB | 3,496 KiB |

Startup PSS fell 17%, while the kernel’s estimate of system memory in use fell by only 76 KiB. Some reads shifted to the first Web visit, which took 122 ms longer.

### Why choose MoonBit’s LLVM backend?

OpenLepus uses the same LLVM tools for Linux and firmware. MoonBit emits LLVM intermediate representation (IR) directly, so we can inspect and select code before generating machine instructions. For example, the [UEFI build](tools/firmware.mbtx) extracts just the boot entry point and the functions it calls. On Linux, MoonBit’s C backend with Clang and LLD can apply the same service grouping and startup order.

In a [separate comparison](https://github.com/openlepus/openlepus/pull/511), both backends grouped functions by service and startup phase and used a full SquashFS root. Median peak PSS for the build process tree was 1,007 MiB with LLVM and 1,415 MiB with C. Across six paired ARM64 QEMU runs, the six services had similar median startup PSS (6,671 KiB with LLVM and 6,694 KiB with C). The C build showed live Web status sooner (682 ms with C vs. 808 ms with LLVM) and sustained higher HTTPS and DNS throughput. Performance on BPI-R3 hardware still needs verification.

## Development

Try the [read-only dashboard](docs/development.md#read-only-demo) on Linux or [test the router in QEMU](docs/testing.md). The dashboard needs JavaScript modules.

[Contributing](CONTRIBUTING.md) · [Open issues](https://github.com/openlepus/openlepus/issues)

## License

Code and documentation use [Apache 2.0](LICENSE) unless otherwise noted. See the [third-party firmware notices](docs/firmware-licenses.md) for image components.
