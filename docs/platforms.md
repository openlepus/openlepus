# Platforms and image scope

Use the [first-use guide](getting-started.md) for v0.0.1 installation and recovery. The RC1 Live image boots into RAM and has no upgrade path to the installed system. The [ten wired checks](first-release.md) cover TF qualification. A successful emulator run covers only the emulated target.

| Target | Available behavior | Scope and limits |
| --- | --- | --- |
| [BPI-R3 Live](getting-started.md) | Wired LAN HTTPS, DHCPv4, DNS, WAN IPv4, NAT and network trials | TFTP boot into RAM. MMC is disabled. Power cycling discards changes. No Wi-Fi, SFP, installation, OTA or interactive Shell. NTP observes sources without setting the clock or serving clients. |
| [BPI-R3 installed TF](tf-qualification.md) | Persistent identity, settings and leases, Web restart and reset, A/B repair and rollback | Use the [v0.0.1 Rescue image and Linux package](https://github.com/openlepus/openlepus/releases/tag/v0.0.1) together on fresh Compact media. |
| [Release demos in QEMU](qemu.md) | BPI-R3 installation and browser management, ESP32-C3 plug dashboard and simulated relay | Use the emulator EFI for the virtual board. The C3 guest does not emulate C2 Wi-Fi, Internet sharing or metering. |
| [Linux development guests](testing.md) | ARM64 virt and emulated BPI-R3 routing and management | Development and regression tests. Simulated radio, maintenance Shell and installed A/B images belong to specific labs. |
| [UEFI](../platform/efi/) | Pre-boot Web Rescue and media diagnostics. Optional DHCPv4 can run alone or with local DNS or mDNS. Compact SD uses DHCPv4, mDNS and HTTPS | Compact factory builds also ran on BPI-R3. Compact writes require a matching SD image and unsigned package. The [factory profile](bpi-r3-hardware.md#factory-identity-on-fresh-compact-media) enrolls on first boot. Legacy installers use separate [virtual firmware profiles](firmware.md). |
| [U-Boot](../platform/uboot/) | Read-only Web Rescue over HTTP at a fixed address | QEMU coverage. No DHCP, DNS, mDNS, TLS or block access. |
| [ESP32-C2 smart plug](../platform/rtos/) | FreeRTOS, local Web UI and mDNS. Separate profiles for station mode, setup AP and simultaneous station plus hotspot. The AP serves DHCPv4 and DNS | Experimental. The [saved hotspot build](../platform/rtos/trial.md) persists across restarts and supports manual recovery. The saved hotspot shares the Wi-Fi password. |

Web Rescue runs only in UEFI or U-Boot recovery mode. Normal boot and LAN management work without it.

Use [spare-card recovery](tf-qualification.md#recover-with-a-spare-card) for the installed TF profile. [Physical Web Rescue acceptance](https://github.com/openlepus/openlepus/issues/14) is separate.
