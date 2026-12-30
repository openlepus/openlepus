# Platforms and image scope

The [v0.0.1 candidate](getting-started.md) offers two hardware trials. The [ten wired checks](first-release.md) also cover internal TF qualification. A successful emulator run covers only the emulated target.

| Target | Available behavior | Scope and limits |
| --- | --- | --- |
| [BPI-R3 Live](getting-started.md) | Wired LAN HTTPS, DHCPv4, DNS, WAN IPv4, NAT and network trials | TFTP boot into RAM. MMC is disabled. Power cycling discards changes. No Wi-Fi, SFP, installation, OTA or interactive Shell. NTP observes sources without setting the clock or serving clients. |
| [BPI-R3 installed TF](tf-qualification.md) | Persistent identity, settings and leases, Web restart and reset | Internal qualification on expendable media. No public TF image. |
| [Linux in QEMU](testing.md) | ARM64 virt and emulated BPI-R3 routing and management | Development and regression tests. Simulated radio, maintenance Shell and installed A/B images belong to specific labs. |
| [UEFI](../platform/efi/) | Pre-boot Web Rescue and media diagnostics. Optional DHCPv4 can run alone or with local DNS or mDNS. Compact SD uses DHCPv4, mDNS and HTTPS | QEMU coverage. Compact writes require a matching SD image and unsigned package. The [factory profile](bpi-r3-hardware.md#factory-identity-on-fresh-compact-media) enrolls on first boot. Legacy installers use separate [virtual firmware profiles](firmware.md). |
| [U-Boot](../platform/uboot/) | Read-only Web Rescue over HTTP at a fixed address | QEMU coverage. No DHCP, DNS, mDNS, TLS or block access. |
| [ESP32-C2 smart plug](../platform/rtos/) | FreeRTOS, local Web UI and mDNS. Wi-Fi station, setup AP or both. The AP serves DHCPv4 and DNS | Experimental. The [public trial](getting-started.md) needs an unloaded plug and manual recovery. [Relay control and APSTA](../platform/rtos/trial.md) require guarded builds. Public IPv4 forwarding is opt-in. The default image is for disposable media only. |

Web Rescue runs only in UEFI or U-Boot recovery mode. Normal boot and LAN management work without it.

Use [spare-card recovery](tf-qualification.md#recover-with-a-spare-card) for the installed TF profile. [Physical Web Rescue acceptance](https://github.com/openlepus/openlepus/issues/14) is separate.
