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

OpenLepus is an open-source operating system for home routers, managed through a local Web interface. When Linux cannot boot or the normal dashboard is unavailable, independent [Web Rescue](#web-rescue) provides local diagnostics. A provisioned recovery build also lets you repair the system from a browser.

OpenLepus includes a **DHCPv4 server and DNS forwarder**. Linux uses them to assign addresses, resolve local names and forward queries upstream. UEFI Web Rescue runs without Linux and can optionally use the same protocol code to give a directly connected computer a temporary address and resolve `rescue.test`.

> [!WARNING]
> **OpenLepus Linux has run on a physical BPI-R3.** The UEFI and U-Boot Web Rescue paths shown here were tested in QEMU. Use disposable virtual disks for the emulator builds and follow the [separate hardware guide](docs/bpi-r3-hardware.md) for a physical BPI-R3.

## Run the prototype

[Set up the build environment](docs/development.md#toolchain) on an x86-64 Linux host. Both the dashboard and the recovery page require JavaScript and a browser that supports WebAssembly garbage collection (Wasm GC) and the `js-string` builtins.

- [BPI-R3 emulation](docs/testing.md#install-the-bpi-r3-emulator) boots a virtual microSD card through MT7986 firmware and tests wired management, DHCP and DNS through the MT7531 switch.
- [Standalone wired image](docs/testing.md#standalone-wired-image) tests the built-in DHCPv4 and DNS services on QEMU `virt`. The [interactive wired lab](docs/testing.md#wired-device) uses a separate reference image to try dashboard changes over HTTPS.
- [Three-guest lab](docs/testing.md#open-a-session) adds a controlled upstream, a DHCP client and simulated Wi-Fi. Monitor traffic and verify automatic rollback on timeout.
- [Firmware and recovery tests](docs/firmware.md#reproduce-the-tests) exercise Web Rescue, signed updates and boot fallback. Access the HTTP recovery page only on the isolated virtual network.

## When the WAN goes down

The gateway stops replying and the WAN lease expires. Local DNS stays ready and the LAN address remains reachable. A new lease brings a different gateway and resolver. The dashboard shows which checks recovered.

<details>
<summary>Watch the 14-second dashboard demo with simulated data</summary>

![WAN traffic falls to zero. Two LAN leases remain visible while upstream DNS times out. A new WAN address appears and traffic resumes.](assets/demo/dashboard-en.gif)

</details>

[Reproduce the outage with an independent client](docs/testing.md#demonstrate-a-wan-outage) · [Compare platform capabilities](docs/baseline.md#capabilities-by-profile)

## Runtime environments

The [architecture](docs/architecture.md#architecture-boundaries) separates what a feature does from how you invoke it, which I/O it needs and how it ships. Each image enables a [specific set of services](docs/architecture.md#service-targets). [Supported operations](docs/architecture.md#platform-scope) can differ by platform. For example, UEFI Rescue can answer local DNS questions while Linux can also forward them upstream.

![Views receive device state and submit requests. Linux and pre-boot Web Rescue enforce operations using portable MoonBit rules. Linux, UEFI, U-Boot and Zephyr adapters supply different network and storage capabilities; the RTOS switch has only been run in QEMU.](docs/diagrams/architecture-en.svg)

### FreeBSD ARM64

The experimental [FreeBSD ARM64 target](platform/freebsd/) runs an authenticated Router dashboard with two virtual NICs, OpenLepus DHCP and DNS, IPv4 forwarding and PF NAT. Try a LAN subnet, reconnect at the new address and confirm within 30 seconds. The controller rolls back even while Manager is down. State lasts for one boot. Physical BPI-R3 ports remain unverified.

### Zephyr RTOS switch

The [RTOS target](platform/rtos/) provides a five-port software switch with VLAN, DHCPv4, local DNS and Web management. **It has only been run in QEMU**, not on physical hardware. Its unauthenticated HTTP interface is intended for isolated lab networks. See the [build and verification guide](tests/zephyr/README.md).

### Linux services

The [standalone wired and BPI-R3 images](docs/service-management.md#current-images) and the [installed virtual device](docs/firmware.md#choose-a-boot-path) package the manager, network controller, HTTPS, DHCP, DNS and NTP roles in one multi-call ELF per image. Each service starts through a hard link under `/sbin` without a `lepus` prefix. Ordinary maintenance commands use `/bin`. The program uses `argv[0]` to select a role and checks separately whether it may run. PID 1 is a separate executable.

Packaging common code once reduces duplication in the image. Linux can also share the executable's read-only code pages across these processes, reducing duplicated memory use. Each role retains its own heap, stack and runtime state in a separate process.

- **Control plane** — PID 1 supervises the Web manager and network controller separately. The controller applies network settings and starts the HTTPS worker on the wired LAN. The worker validates the request and sends a typed request to the manager over a Unix domain socket.
- **Live dashboard** — Each page requests [server-sent events](docs/reactivity.md#read-only-event-subscription). HTTP/2 lets tabs share a connection. With HTTP/1.1 the dashboard requests short batches so other requests can use the connection between batches.
- **Network services** — The DHCPv4 server restores saved leases after a restart. The DNS forwarder resolves names from those leases even when the upstream is unavailable. The network controller runs the OpenLepus WAN DHCP client in-process.

These device images start the OpenLepus DHCPv4 server and DNS forwarder on first boot with no dnsmasq fallback. The [experimental NTP worker](docs/time.md#first-implementation-linux-only) probes WAN DHCP time sources without adjusting the clock or serving LAN clients. The [comparison lab](docs/service-providers.md) retains dnsmasq as a reference.

### Maintenance toolbox

The [maintenance toolbox](https://github.com/openlepus/openlepus/issues/238) aims to give Web, command-line tools, the optional Shell and automation the same typed operations. For example, the [media probe](libs/model/rescue/media_probe.mbt) decides which blocks to read. On installed virtual systems, Linux exposes read-only media diagnosis through the local commands and HTTPS dashboard; UEFI Rescue reads blocks through firmware. Recognizing a layout does not verify its contents or authorize writes. The current U-Boot adapter has no block access.

The default installed image omits Shell. The experimental [maintenance and development profiles](docs/firmware.md#installed-maintenance-profile) can include `/bin/lsh`. On 0.0.1 demo media, anyone with UART access can press Enter to use the shell without a password. Keep the console physically isolated. Removing its hard link hides that entry. Excluding the code requires a build without Shell. Production operation and recovery must work through Web alone. The standalone, BPI-R3 and installed production images omit BusyBox. [Legacy serial recovery](https://github.com/openlepus/openlepus/issues/17) and isolated reference fixtures still use it.

### Web Rescue

Web Rescue serves a local HTTP page before Linux starts. It can operate with an unavailable system disk when loaded independently of it. The [UEFI application](docs/firmware.md#offline-installation-and-browser-repair) and the [U-Boot standalone application](docs/testing.md#verify-standalone-u-boot-rescue-in-qemu) use the same MoonBit server, built as `rescue.efi` and `rescue.bin` respectively. The default profiles use a fixed IP address and serve read-only diagnostics. BPI-R3 QEMU verifies both recovery entry points. Physical recovery is qualified separately.

Web Rescue runs independently of the Linux management service. An unreachable dashboard alone does not trigger automatic Rescue; use the recovery entry provided by the boot path.

On an isolated recovery link, a UEFI build with [DHCPv4](docs/testing.md#dhcp-in-web-rescue) can issue up to four short leases in memory. Enabling [local DNS](docs/testing.md#dns-in-web-rescue) as well lets the client open `http://rescue.test/`. Rescue does not read Linux leases or forward DNS queries upstream.

With UEFI Rescue provisioned for the device, you can enter its authorization code and upload a signed system package.

- **Install OpenLepus** on a supported blank disk. If installation is interrupted, you can resume it with the same package.
- **Repair OpenLepus.** Web Rescue writes the image to the inactive system slot, preserving the device identity and settings.

The default BPI-R3 emulator image boots Linux from microSD. Track [same-card Web Rescue verification](https://github.com/openlepus/openlepus/issues/180) separately from [physical recovery acceptance](https://github.com/openlepus/openlepus/issues/14). The separate [EFI loader](docs/firmware.md#efi-recovery) boots Linux from recovery slot R.

### Device control plane

The router's [control plane](docs/control-plane.md) compares the desired configuration with observed state and restores failed services. Try a new LAN address, then close the browser or restart the Web manager. Forwarding continues. If you miss the confirmation deadline, the network controller restores the previous address.

The dashboard is a [projection of device state](docs/architecture.md#device-state-and-its-projections). On reconnect it reads a fresh snapshot and follows subsequent updates. The device validates each request and decides the outcome. The UI uses [typed messages](docs/i18n.md#resource-bundles) to present the result and remaining time in your chosen language. Before Linux boots, Web Rescue independently shows what the firmware can observe.

## Isomorphic design

[Sans-I/O protocol cores](docs/architecture.md#network-protocol-cores) take bytes, events and explicit time and return typed actions. Adapters run the timers, send packets and report outcomes. The same separation lets us test rollback and diagnostic decisions without a device.

**DHCPv4 and DNS** — Linux workers and UEFI Web Rescue share [DHCPv4 lease logic](libs/model/service/dhcp/) and [DNS message handling](libs/model/service/dns/). Linux uses sockets and persistent storage. The UEFI application handles packets and timers in its own [event loop](docs/architecture.md#service-targets).

**Network configuration validation** — The browser and the device control plane share a [configuration model and validation rules](libs/model/settings.mbt). The browser flags a proposed LAN address within the DHCP pool before submission. Before applying the configuration, the control plane repeats the validation and checks the address against current DHCP leases.

**System updates and recovery** — On the Direct EFI path, the browser, Linux updater and Web Rescue share an [`.olup` parser](libs/model/rescue/stream.mbt). The browser displays the version. The device verifies the signed manifest, then checks and writes each block. On the legacy EFI loader path, Linux verifies the entire `.olst` package before writing.

## Protocol proofs

OpenLepus uses [MoonBit formal verification](https://docs.moonbitlang.com/en/latest/language/verification.html) for selected properties of production functions. For example, [the trial contract](libs/model/service/trial.mbt) requires rollback even if confirmation arrives exactly at the deadline. Tests check which saved settings are restored and whether the device actually restores them.

- **DHCPv4 and DNS** — An ARP probe can proceed to the ownership check only after the observation window and a drained queue. DHCP replies fit a 1500-byte IPv4 datagram. Decoded DNS-over-TCP lengths must be positive and within the configured bounds.
- **HTTPS** — The rules check request body limits, the remaining TLS input budget and when an HTTP/2 upload may forward its final byte.
- **Web Rescue and service probes** — Contracts check HTTP and event stream deadlines, selected conditions for partial DNS frames and the window for a deferred probe reply.

[Run the proofs](docs/development.md#protocol-proofs) with the pinned SDK and Z3. Tests cover byte decoding, clock wraparound, adapter behavior and exchanges with independent clients.

## Roadmap

- **[Network overview](https://github.com/openlepus/openlepus/issues/5) (virtual router)** — Inspect WAN rates, gateway replies and client observations on phones and desktops. The dashboard flags stale readings and keeps trial deadlines visible while you inspect past traffic.
- **[IPv4 settings](docs/control-plane.md#wired-ipv4-changes) (virtual router)** — Choose a LAN subnet and address pool. Use a static WAN or [obtain the address, gateway and DNS server via DHCP](docs/control-plane.md#wan-leases). Local management stays available when the WAN lease expires.
- **[First setup](docs/testing.md#first-setup) (virtual router)** — Verify the device certificate against the setup card and open the HTTPS dashboard offline. Use a trusted LAN only. Anyone who can reach the dashboard can change settings without signing in. Try a new LAN address and reconnect to confirm it. If the trial expires, the previous address returns.
- **[Diagnostics](docs/firmware.md#diagnose-a-router-and-regain-access) (virtual router)** — Check the age and result of uplink, DNS, service and storage observations. On an installed system, confirm a restart and watch the dashboard reconnect after boot.
- **Hardware pilot (planned)** — Verify [wired management](https://github.com/openlepus/openlepus/issues/13) and [recovery](https://github.com/openlepus/openlepus/issues/14) on a Banana Pi BPI-R3 before enabling updates. Test [Wi-Fi](https://github.com/openlepus/openlepus/issues/15) separately and publish [performance metrics and recovery times](https://github.com/openlepus/openlepus/issues/19).
- **Visual network configuration (planned)** — Support editing the LAN address and DHCP pool in the topology view. A dry run will identify affected interfaces and services and assess the risk of losing management access.

## Contribute

[Contribution guide](CONTRIBUTING.md) · [Open issues](https://github.com/openlepus/openlepus/issues) · [Architecture](docs/architecture.md) · [Development guide](docs/development.md)

## License

OpenLepus source code and documentation use the [Apache License 2.0](LICENSE) unless otherwise noted. Third-party components in system images retain their own licenses. The [EFI dependency inventory](docs/firmware-licenses.md) records permissive application dependencies, selected license alternatives and separately licensed external firmware.
