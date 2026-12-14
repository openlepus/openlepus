<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/brand/logo-white.svg">
    <img src="assets/brand/logo.svg" width="360" alt="OpenLepus">
  </picture>
</p>

<p align="center">English · <a href="README_zh_CN.md">简体中文</a></p>

# OpenLepus OS

OpenLepus is a locally managed operating system for home routers. See who is connected, try new network settings and recover a broken installation from a browser on your LAN. The management interface works without an internet connection.

**Development status** — The reference system runs on ARM64 QEMU guests with simulated Wi-Fi and a controlled upstream. Physical routers, radio performance and public internet access are unverified. Use disposable virtual disks only.

## Try the dashboard

On x86-64 Linux, install the [development tools](docs/development.md) and run this command from the repository root.

```sh
tools/demo.sh
```

Open [127.0.0.1:8787](http://127.0.0.1:8787/) in Chrome. This read-only demo shows your Linux host's memory and uptime. It leaves your network configuration untouched. Set `OPENLEPUS_PORT=0` to let the system choose a free port and use the URL printed at startup.

## Run the virtual router

The [isolated lab](docs/testing.md) adds a router, a client and an upstream guest. It exercises features that the host demo does not expose.

- **Local administration** — Watch addresses, traffic, DHCP leases, wireless associations and update progress change live over HTTPS. Switch between English and Simplified Chinese.
- **Network changes** — Try wired or Wi-Fi settings for 30 seconds. If you lose access and cannot confirm, the router restores the previous settings.
- **System updates** — Stream a signed update into the inactive slot. An unconfirmed trial reboots after 90 seconds.
- **Factory reset** — Restore wired and Wi-Fi defaults while keeping device identity and both system slots. The [direct U-Boot image](docs/firmware.md#boot-and-update-rules) also preserves files in `/data`.
- **Pre-boot recovery** — Inspect, install or repair a virtual system even when Linux cannot start. Follow disk checks and installation progress directly in the browser.

## Inside the project

[Architecture](docs/architecture.md) · [Device control plane](docs/control-plane.md) · [Reactive Web](docs/reactivity.md) · [Development](docs/development.md) · [System tests](docs/testing.md) · [Firmware and recovery](docs/firmware.md) · [Translations](docs/i18n.md) · [Contributing](CONTRIBUTING.md)
