# Platforms and image scope

The v0.0.1 release target is the **wired Banana Pi BPI-R3 booting Linux from fresh TF media**. Linux has run on the board. The [ten release checks](first-release.md) track acceptance of a specific image and card. A successful emulator run covers only the emulated target.

| Target | Available behavior | Scope and limits |
| --- | --- | --- |
| [Linux on BPI-R3](getting-started.md) | Offline LAN HTTPS, DHCPv4, local and forwarded DNS, WAN IPv4, NAT, network trials, restart and reset | Release preparation. No physical Wi-Fi, SFP, onboard install, online upgrade or interactive Shell. NTP observes sources without setting the clock or serving clients. |
| [Linux in QEMU](testing.md) | ARM64 virt and emulated BPI-R3 routing and management | Development and regression tests. Simulated radio, maintenance Shell and installed A/B images belong to specific labs. |
| [UEFI](../platform/efi/) | Pre-boot Web Rescue and media diagnostics. Optional DHCPv4 can run alone or with local DNS or mDNS. Compact SD uses DHCPv4, mDNS and HTTPS | QEMU coverage. Compact writes require a personalized [SD card](bpi-r3-hardware.md#compact-sd) and matching signed package. Legacy installers use separate [virtual firmware profiles](firmware.md). |
| [U-Boot](../platform/uboot/) | Read-only Web Rescue over HTTP at a fixed address | QEMU coverage. No DHCP, DNS, mDNS, TLS or block access. |
| [ESP32-C2 smart plug](../platform/rtos/) | FreeRTOS, local Web UI and mDNS. Wi-Fi station, setup AP or both. The AP serves DHCPv4 and DNS | Tested on hardware. [Relay control and APSTA](../platform/rtos/trial.md) require guarded builds. Public IPv4 forwarding is opt-in. The default image is for disposable media only. |

Web Rescue runs only in UEFI or U-Boot recovery mode. Normal boot and LAN management work without it.

Use [spare-card recovery](getting-started.md#recover-with-a-spare-card) for the wired target. [Physical Web Rescue acceptance](https://github.com/openlepus/openlepus/issues/14) is separate.
