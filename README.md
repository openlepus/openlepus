<p>
  <img src="assets/brand/logo.svg" width="286" alt="OpenLepus">
</p>

<p>
  <a href="https://github.com/openlepus/openlepus/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI on main"></a>
  <a href="https://github.com/openlepus/openlepus/actions/workflows/guest.yml?query=branch%3Amain"><img src="https://github.com/openlepus/openlepus/actions/workflows/guest.yml/badge.svg?branch=main" alt="ARM64 system tests on main"></a>
  <a href="https://coveralls.io/github/openlepus/openlepus?branch=main"><img src="https://coveralls.io/repos/github/openlepus/openlepus/badge.svg?branch=main" alt="Line coverage on main"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache_2.0-blue" alt="License: Apache 2.0"></a>
</p>

<p>English · <a href="README_zh_CN.md">简体中文</a></p>

# OpenLepus

OpenLepus is the open-source project behind **OpenLepus Router**, a home router operating system written in MoonBit. Connect over Ethernet to manage the router from a local Web dashboard, even without Internet access or a synchronized clock.

[Download RC2](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.2) for the BPI-R3 Web Rescue image, its Linux installation package and the separate ESP32-C2 plug application. [RC1](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.1) contains the older RAM-only router and timed plug trial.

[First use and recovery](docs/getting-started.md) · [Platforms and limits](docs/platforms.md) · [Release checks](docs/first-release.md)

> [!WARNING]
> Physical tests cover only the BPI-R3 (2 GB DDR4) and HYDIZI HY-ZGCZ008 smart plug (batch 27) described below. We have not tested other hardware. Check the model, revision and storage layout before writing. Back up the original firmware and settings offline and verify the [recovery procedure](docs/getting-started.md). Keep the original TF card intact and use a spare. Installing the plug application overwrites the previous firmware. The new build has no time limit. Keep the original application for optional recovery. Published RC1 still enters Safeboot after five minutes.
>
> The wired target has no Web login. Anyone who can reach the dashboard can administer the router. Connect one trusted computer directly and unplug the WAN during setup.

## Try QEMU without hardware

Download either guest on an x86-64 Linux computer, start it with the linked commands and open the dashboard in a local browser. No build or SD card is required.

| BPI-R3 router emulator | ESP32-C3 plug emulator |
| --- | --- |
| [![Virtual router in Chromium beside the QEMU console](assets/demo/qemu-router.gif)](assets/demo/qemu-router.mp4) | [![Simulated plug switch and GPIO changes in QEMU](assets/demo/qemu-plug.gif)](assets/demo/qemu-plug.mp4) |
| [Download and run](docs/qemu.md#bpi-r3) · [▶ Watch (2:19)](assets/demo/qemu-router.mp4) | [Download and run](docs/qemu.md#esp32-c3) · [▶ Watch (0:45)](assets/demo/qemu-plug.mp4) |
| Use the guide’s Chromium command to visit Web Rescue, install Linux and open the dashboard. | Visit `http://127.0.0.1:18184/` to operate the mock relay. Wi-Fi, Internet sharing and voltage readings require hardware. |

## Install on a BPI-R3

Local builds passed installation on 256MB, 8GB and 32GB cards. We tested interrupted upgrades and rollback on 256MB and 32GB.

1. [Verify the downloads](docs/getting-started.md), write the decompressed Rescue image to a spare TF card and [set SW1 for TF boot](docs/getting-started.md#bpi-r3-installation-and-repair) before powering on. See the [first-visit warning](docs/getting-started.md#first-visit) before continuing.
2. Open [Web Rescue](https://rescue.local). Select the matching unsigned package from a trusted source and check the BPI-R3 SD target and version. Check the box to confirm the disk write, then select **Install and restart**.
3. Follow the write and verification progress. Keep the cable connected while the computer renews its lease. Open the [router dashboard](https://router.local) and expect a separate certificate warning.

Both `.local` names resolve via mDNS on the wired LAN. Rescue assigns the client an address over DHCPv4 and serves the installer over HTTPS. Linux advertises `router.local` and also provides ordinary DNS.

[Compact SD layout and recovery](docs/bpi-r3-hardware.md#compact-sd)

[Watch the BPI-R3 recording (MP4, 3:21)](assets/demo/bpi-r3.mp4) · [Web Rescue screenshot](assets/demo/bpi-r3-rescue.png)

Follow a physical BPI-R3 from writing a 256MB TF card on Linux through U-Boot and UEFI Web Rescue to the Linux dashboard. Watch the browser alongside selected live serial output. The write and readback waits are sped up. This local build includes changes after RC2. Use your own filenames and device path.

## What the router does

- Assign LAN addresses with DHCPv4 and resolve local lease names even when the WAN is down.
- Obtain WAN settings via DHCP or use a static address. Forward DNS queries upstream and route IPv4 traffic with NAT.
- Try a LAN change and reconnect to confirm it. The router restores the previous settings if the trial expires, even with the dashboard closed.
- Restart with confirmed settings and eligible leases, or reset the network while keeping the device identity.

<p align="center">
  <img src="assets/demo/bpi-r3-en.png" width="320" alt="BPI-R3 dashboard in a 390 px browser viewport. The OpenLepus Router logo and status remain visible while scrolling to system information.">
</p>

## Architecture

The Linux router runs network services in separate processes. Web Rescue and the [ESP32-C2 smart plug](platform/rtos/) each run their services in an event loop. Web Rescue runs only in UEFI or U-Boot recovery mode.

![The router, Web Rescue and IoT smart plug run their own network services and share a portable MoonBit core.](docs/diagrams/architecture-en.svg)

> **Just for fun, we turned the smart plug into a Wi-Fi router.** It performed surprisingly well. In [hardware tests](platform/rtos/trial.md#comparing-intermediate-queue-limits), a computer connected through the plug reached median HTTPS rates of 3.73 Mbit/s down and 3.01 Mbit/s up, including connection setup.

## Tested hardware

| Component | [Banana Pi BPI-R3](https://docs.banana-pi.org/en/BPI-R3/BananaPi_BPI-R3) router board | [HYDIZI HY-ZGCZ008](https://shop584181904.taobao.com/) metering smart plug (batch 27) |
| --- | --- | --- |
| Photo | ![Banana Pi BPI-R3 router board](assets/hardware/bpi-r3.webp) | ![HYDIZI HY-ZGCZ008 smart plug](assets/hardware/hy-zgcz008.webp) |
| SoC | MediaTek MT7986 (Filogic 830), four Arm Cortex-A53 cores up to 2 GHz | Espressif [ESP32-C2](https://documentation.espressif.com/esp8684_datasheet_en.pdf) rev. 2.0, single 32-bit RISC-V core at 120 MHz, 26 MHz crystal |
| Memory | 2 GB DDR4 | 272 KB SRAM including 16 KB for cache |
| Storage | 8 GB eMMC, 128 MB SPI NAND, microSD slot | 4 MiB flash, reported flash ID `1640C8` |
| Networking and peripherals | MT7531A switch, five Gigabit Ethernet ports, two 2.5 GbE SFP ports, dual-band Wi-Fi 6 | 2.4 GHz Wi-Fi, relay on GPIO6, BL0942 power meter on UART1 |
| OpenLepus hardware tests | Linux booted from microSD with one wired WAN port and four bridged LAN ports | ESP-IDF v5.5.5 / FreeRTOS with Wi-Fi station, setup AP, simultaneous AP and station, power control and metering |

The hardware specifications include onboard Wi-Fi and SFP, which the [wired BPI-R3 tests](docs/bpi-r3-hardware.md) did not exercise.

The HYDIZI link opens the manufacturer’s Taobao shop listed in the [device directory](https://templates.blakadder.com/HYDIZI_HY-ZGCZ008.html). Check the batch and metering hardware on the unit.

[Watch the plug installation and Internet test (MP4, 2:20)](assets/demo/hy-zgcz008.mp4) · [Preflight and recovery](docs/getting-started.md#experimental-esp32-c2-plug)

The plug shipped with a custom Chinese build of Tasmota 15.5.0. We later flashed a custom Tasmota 16.1.0 build with a flash fast-read fix. The [OpenLepus trials](platform/rtos/trial.md) kept the 832 KiB Safeboot recovery partition and ran in the 2,880 KiB application slot. The filesystem occupies another 320 KiB. We restored the saved firmware after testing and verified it against the backups.

Sans-I/O protocols process packets, events and time. Platform adapters handle I/O. In setup mode, the FreeRTOS plug uses the same DHCPv4 and DNS rules as the router.

[Explore the architecture](docs/architecture.md) · [Compare platform capabilities](docs/platforms.md)

## Known issues

**Large TF cards.** Linux may warn about the backup GPT position. Leave it in place. Moving it to the end of the card prevents Rescue from recognizing the layout. Extra space stays unallocated.

**BPI-R3 TF boot.** On one new 32 GB card, U-Boot intermittently failed to read the environment or FIT before Linux started. Compact firmware RC2 limits U-Boot SD reads to 25 MHz. The same card [passed repeated boot tests](https://github.com/openlepus/openlepus/issues/328#issuecomment-8212200311). The cause remains unconfirmed. Power off before switching to a known-good spare.

## Q & A

### Why build DHCP, DNS, mDNS and HTTP services?

Web Rescue must answer HTTP requests before Linux starts, but many existing servers depend on operating system features that firmware lacks. OpenLepus separates protocol logic from I/O. This lets [UEFI and U-Boot](docs/architecture.md#web-rescue) share a recovery application and lets the Linux router and FreeRTOS plug share DHCP and DNS rules. OpenLepus still uses existing libraries such as lwIP for transport.

### Why keep DHCP in Web Rescue when mDNS is available?

mDNS tells the computer which address belongs to `rescue.local`. The computer also needs an address of its own. [UEFI Web Rescue](docs/architecture.md#web-rescue) offers a short DHCP lease so a directly connected computer can use IPv4 even if it never configures a link-local address.

### Why do Linux services share a multi-call binary?

Statically linking each service separately puts a copy of the MoonBit runtime and common libraries in every executable. A [multi-call binary](docs/architecture.md#linux-processes) lets several command names point to one executable. Each service runs in its own process, and Linux can share the read-only code pages.

In an [early ARM64 QEMU experiment](https://github.com/openlepus/openlepus/pull/511), four services (including two test workers) shared one executable and the system’s first process (PID 1) ran separately. Across ten boots per layout, median total proportional set size (PSS) for the five processes fell from **3,804 to 2,588 KiB (32%)**. PSS divides the cost of each shared page among the processes using it.

### Why group functions in the multi-call binary?

Linux loads code in fixed-size blocks called pages. If three small functions needed at startup sit on three different pages, Linux may need to load all three pages even if the functions would fit on one. [Release builds](docs/development.md#choosing-a-build-tool) trace a QEMU boot and place those functions together to reduce reads. [BPI-R3 U-Boot](docs/bpi-r3-hardware.md#compact-sd) still reads the entire compressed root filesystem for verification before Linux starts.

## Development

Try the [read-only dashboard](docs/development.md#read-only-demo) on Linux or [test the router in QEMU](docs/testing.md). The dashboard needs JavaScript modules.

[Contributing](CONTRIBUTING.md) · [Open issues](https://github.com/openlepus/openlepus/issues)

## License

Code and documentation use [Apache 2.0](LICENSE) unless otherwise noted. See the [third-party firmware notices](docs/firmware-licenses.md) for image components.
