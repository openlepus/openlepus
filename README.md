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

**One networking core. From firmware to the Web.**

OpenLepus is an open-source project that uses MoonBit from network services to the browser interface. Its home router operating system, **OpenLepus Router**, supports installation and repair before Linux boots. Connect directly to a BPI-R3 over Ethernet to use Web Rescue in your browser, even without Internet access.

⚡ **Just because we can · Turning a smart plug into a router**

We ran the router’s DHCP and DNS logic on an ESP32-C2 smart plug with just 272 KB of SRAM. The plug joined an upstream Wi-Fi network while hosting its own hotspot. A computer connected to the hotspot received its network settings automatically and accessed the Internet through the plug.

The experiment demonstrates how portable the networking core is. **We don’t recommend using a smart plug as an everyday router.** [Watch the hardware demo (2:13)](#turning-a-smart-plug-into-a-router)

> [!NOTE]
> **v0.0.1 is a proof of concept.** We’ve tested basic installation, connectivity and management on the hardware below. Long-term production use remains untested. Try it on spare hardware or in an emulator.

[↓ RC3 assets](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.3) · [▶ Watch the demos](#how-to-use-openlepus) · [→ First use and recovery](docs/getting-started.md)

## OpenLepus architecture

The Linux router, pre-boot Web Rescue and the FreeRTOS application share networking code written in MoonBit. Protocols process packets and timer events. Platform adapters handle I/O. The MoonBit JS dashboard shares data models and validation rules with the device.

![The router, Web Rescue and IoT smart plug run their own network services and share a portable MoonBit core.](docs/diagrams/architecture-en.svg)

Linux runs each network service in its own process. Web Rescue runs only in UEFI or U-Boot recovery mode. Like the FreeRTOS application, it schedules work in an event loop. [Explore the architecture](docs/architecture.md)

## Tested hardware

The last row lists the features tested on each device. Other models, batches and hardware revisions remain untested.

| Component | [Banana Pi BPI-R3](https://docs.banana-pi.org/en/BPI-R3/BananaPi_BPI-R3) router board | [HYDIZI HY-ZGCZ008](https://item.taobao.com/item.htm?id=788172919569) metering smart plug (batch 27) |
| --- | --- | --- |
| Photo | ![Banana Pi BPI-R3 router board](assets/hardware/bpi-r3.webp) | ![HYDIZI HY-ZGCZ008 smart plug](assets/hardware/hy-zgcz008.webp) |
| SoC | MediaTek MT7986 (Filogic 830), four Arm Cortex-A53 cores up to 2 GHz | Espressif [ESP32-C2](https://documentation.espressif.com/esp8684_datasheet_en.pdf) rev. 2.0, single 32-bit RISC-V core at 120 MHz, 26 MHz crystal |
| Memory | 2 GB DDR4 | 272 KB SRAM including 16 KB for cache |
| Storage | 8GB eMMC, 128 MB SPI NAND, microSD slot | 4 MiB flash, reported flash ID `1640C8` |
| Networking and peripherals | MT7531A switch, five Gigabit Ethernet ports, two 2.5 GbE SFP ports, dual-band Wi-Fi 6 | 2.4 GHz Wi-Fi, relay on GPIO6, BL0942 power meter on UART1 |
| Tested features | Linux booted from microSD with one wired WAN port and four bridged LAN ports | Wi-Fi station, Internet sharing over Wi-Fi, power control and metering |

## How to use OpenLepus

[🔌 Hardware demos](#hardware-demos) · [💻 QEMU demos](#qemu-demos) · [Installing on hardware](#installing-on-hardware)

### Hardware demos

Download the files for your device. Read the [installation precautions](#installing-on-hardware) before flashing.

#### Boot the BPI-R3 from microSD and install Linux

Download [Rescue image](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-rescue.img.gz) · [Linux package](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-linux.olup)<br>
3:21 · [Install and recover](docs/getting-started.md#bpi-r3-installation-and-repair) · [MP4](assets/demo/bpi-r3.mp4)

<table><tr><td width="640">

https://github.com/user-attachments/assets/67e74099-fc1c-42b1-b03d-717cdad0fb93

</td></tr></table>

The recording shortens the write and readback waits. [Web Rescue screenshot](assets/demo/bpi-r3-rescue.png) · [Mobile dashboard](assets/demo/bpi-r3-en.png)

#### Turning a smart plug into a router

Download [ESP32-C2 firmware](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-esp32c2-app0.bin)<br>
2:13 · [Flash and recover](docs/getting-started.md#experimental-esp32-c2-plug) · [MP4](assets/demo/hy-zgcz008.mp4)

<table><tr><td width="640">

https://github.com/user-attachments/assets/61373853-1943-4a81-abc4-431b810fc1fc

</td></tr></table>

### QEMU demos

On x86-64 Linux, choose a guest and follow the [recorded commands](docs/qemu.md) to open its dashboard in your browser.

#### Install Linux on a virtual router with Web Rescue

Use both BPI-R3 hardware files above, plus [BPI-R3 emulator](https://github.com/openlepus/emulator/releases/download/v0.3.0/openlepus-emulator-v0.3.0-linux-x86_64.tar.gz) · [QEMU Rescue EFI](https://github.com/openlepus/emulator/releases/download/qemu-v0.0.1-rc.2/openlepus-qemu-rescue-v0.0.1-rc.2.tar.gz)<br>
2:19 · [Launch commands](docs/qemu.md#bpi-r3) · [MP4](assets/demo/qemu-router.mp4)

<table><tr><td width="640">

https://github.com/user-attachments/assets/3ead4527-2b4b-47cd-99e6-a455da617c34

</td></tr></table>

#### Control the virtual plug’s relay in a browser

Download [Espressif QEMU](https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/qemu-riscv32-softmmu-esp_develop_9.2.2_20261109-x86_64-linux-gnu.tar.xz) · [ESP32-C3 guest](https://github.com/openlepus/emulator/releases/download/plug-qemu-v0.0.1/openlepus-plug-qemu-esp32c3-v0.0.1.tar.gz)<br>
0:45 · [Run the ESP32-C3 guest](docs/qemu.md#esp32-c3) · [MP4](assets/demo/qemu-plug.mp4)

<table><tr><td width="640">

https://github.com/user-attachments/assets/2265beca-054b-4bdc-98f2-6d82d74a0fce

</td></tr></table>

### Installing on hardware

> [!WARNING]
> Check the model, revision and storage layout before writing. Back up the original firmware and settings offline and verify the [recovery procedure](docs/getting-started.md). Writing the image erases the selected card. Keep the original TF card intact and use a spare. Installing the ESP32-C2 application replaces the original application. Keep the outlet unloaded and attended during installation.
>
> The wired dashboard has no login. Disconnect the WAN and other network cables, then connect one trusted computer directly over Ethernet.

The BPI-R3 and QEMU use the same release image and matching Linux package. Write the unmodified, decompressed Rescue image to the physical card. Only QEMU uses the modified `sd.img` with the replacement boot component.

Follow the [TF card and SW1 instructions](docs/getting-started.md#bpi-r3-installation-and-repair). Upload the matching unsigned Linux package in [Web Rescue](https://rescue.local/). After restart, open the [router dashboard](https://router.local/). Each site has its own [certificate warning](docs/getting-started.md#first-visit).

## Known issues and limitations

**BPI-R3 interfaces and storage.** We tested wired Ethernet only. Onboard Wi-Fi and SFP remain untested. Installation tests used 256MB, 8GB and 32GB cards. Tests on the 256MB and 32GB cards also covered interrupted upgrades and rollback. [Compare platform capabilities](docs/platforms.md)

**Emulation limits.** The ESP32-C3 plug emulator lets you switch a simulated relay. It cannot verify Wi-Fi, Internet sharing or voltage readings on physical ESP32-C2 hardware.

**Large TF cards.** Linux may warn about the backup GPT position. Leave it in place. Moving it to the end of the card prevents Rescue from recognizing the layout. Extra space stays unallocated.

**BPI-R3 TF boot.** On one new 32GB card, U-Boot intermittently failed to read the environment or FIT before Linux started. The updated Compact firmware limits U-Boot SD reads to 25 MHz. The same card [passed repeated boot tests](https://github.com/openlepus/openlepus/issues/328#issuecomment-8212200311). The cause remains unconfirmed. Power off before switching to a known-good spare.

## Q & A

### How do services save memory while running in separate processes?

DHCP, DNS and HTTP each run in their own process but share [one multi-call binary](docs/architecture.md#linux-processes). The image stores one copy of the MoonBit runtime and common libraries, and Linux can share read-only code pages across processes.

### How can a router and a smart plug share networking code?

The [protocol core](docs/architecture.md#portable-core) decides how to assign addresses and answer queries. Platform adapters send and receive packets. A fix to a shared DHCP or DNS rule benefits both Linux and FreeRTOS.

### How can I open the recovery page before Linux boots?

When the BPI-R3 boots into [Web Rescue](docs/architecture.md#web-rescue) from microSD, the firmware assigns your computer an address via DHCP and advertises `rescue.local` over mDNS. A direct Ethernet connection is enough, even without Internet access or a manually configured IP address.

### Does closing the browser stop network settings from rolling back?

No. The [router](docs/architecture.md#application-services) controls the timer and rollback. If the trial expires without confirmation, the router restores the last confirmed settings even if the dashboard has disconnected.

---

Code and documentation use [Apache 2.0](LICENSE) unless otherwise noted. See the [third-party firmware notices](docs/firmware-licenses.md) for image components.
