# Architecture

OpenLepus shares MoonBit services across targets. The build selects the application entry points and platform adapters for each image. The [Q & A](../README.md#q--a) explains how these design choices affect memory use, portability and recovery. The [platform table](platforms.md) lists which operations each image exposes.

![The router, Web Rescue and IoT smart plug run their own network services and share a portable MoonBit core.](diagrams/architecture-en.svg)

The [ESP32-C2 plug](../platform/rtos/) runs a smaller FreeRTOS profile. Its MoonBit Native loop controls the relay (simulated by default) and polls bounded events. The [MoonBit JS dashboard](../apps/dashboard/plug/) subscribes to relay state, hardware metrics and available leases over one SSE connection. Its [relay controller](../apps/dashboard/plug/power.mbt) tracks relay state and pending commands. Setup uses the portable DHCPv4 and DNS rules. The [guarded APSTA profile](../platform/rtos/trial.md#simultaneous-ap-and-station-trial) connects to an upstream Wi-Fi network while serving clients on a separate access point.

## Presentation

The [dashboard](../apps/dashboard/) runs in the browser as MoonBit JS. It shares [typed models](../libs/model/) and validation with the device. The Web UI and [optional command line](../services/shell/) expose operations available to the caller. Maintenance commands can run directly or through the interactive `lsh` shell. The device checks access and validates requests against current state.

Each dashboard opens one SSE feed for the page. HTTP/1.1 and HTTP/2 deliver the initial snapshot and subsequent changes on the same response. Collapsing a panel keeps the subscription and history intact. The read-only demo shares matching subscriptions between tabs where Web Locks and BroadcastChannel are available. Reconnecting refreshes the view without replaying commands. A page owns drafts and language selection. The device owns configuration, deadlines and recovery.

## Application services

| Linux service | Responsibility | Shared code |
| --- | --- | --- |
| manager | Handle management requests and publish device state | [Management](../apps/manager/management/) |
| Network controller | Apply network settings, observe connectivity and roll back unconfirmed changes | [Router](../services/router/) and [trial rules](../libs/model/service/trial.mbt) |
| dhcpd | Assign and renew IPv4 leases | [DHCP worker](../apps/daemons/internal/dhcp_worker/) |
| dnsd | Resolve local names, forward queries and optionally advertise the router over mDNS | [DNS server](../apps/daemons/dnsd/server/) |
| httpd | Serve the dashboard and relay management requests | [HTTP exchange and proxy](../apps/daemons/httpd/) |

### Linux processes

The wired router and installed virtual device use hard links to one multi-call executable. Each service runs in its own process. [PID 1](../apps/init/) runs separately and supervises `manager` and `network`. The network controller supervises `httpd`, `dhcpd`, `dnsd` and the `ntpd` observer. The router uses OpenLepus DHCP and DNS without a fallback.

[Dispatch](../services/linux/roles/) selects a role by executable name and checks the image, executable identity, parent, privileges and ownership. The [service isolation tests](testing.md#service-isolation) run real workers on a shared executable and use dnsmasq only in comparison profiles.

### Web Rescue

[Web Rescue](../apps/rescue/server/) runs only in UEFI or U-Boot recovery mode. Normal startup and the router dashboard work independently of it. Both firmware targets build the same recovery application with its own HTTP server for diagnostics and progress events. Only [writable builds](firmware.md) include the [installer](../apps/rescue/installer/) for installation and repair.

The [U-Boot build](../tools/firmware.mbtx) serves read-only diagnostics over HTTP at a fixed address. On UEFI, the [firmware event loop](../apps/rescue/server/pump.mbt) can also serve DHCPv4 alone or with either local DNS or mDNS. When its local DNS service starts successfully, Rescue advertises its own address over DHCP and answers `rescue.test` without upstream forwarding. Compact SD uses HTTPS and mDNS for `rescue.local` and omits the DHCP resolver option.

## Portable core

The [model](../libs/model/) defines messages, configuration rules and decisions such as whether a network trial can still be confirmed. Native programs and the browser can check the same proposal. Only the device can commit it.

### Sans-I/O networking

[DHCPv4](../libs/model/service/dhcp/), [DNS](../libs/model/service/dns/) and [NTP](../libs/model/service/ntp/) process bytes, events and explicit time. They return decisions, outgoing data and deadlines. The protocol has no dependency on a platform, socket or event loop.

For example, the DHCP engine selects an address. The runtime supplies the incoming packet and time, handles any required lease storage and sends the reply. The same decision can run against packet fixtures without a network.

## Platform adapters

Adapters provide packet and stream I/O, storage, clocks, timers and scheduling. They report results and failures to the service and cancel I/O when its owner retires. Platform code lives in [platform](../platform/), [OS integrations](../services/linux/) and target-specific application entry points.

A new target supplies the capabilities its selected services require and builds those services for its runtime. Shared operations keep the same meaning. An image may omit an operation when the required capability is absent. Board support and physical verification remain separate.

## Device state and recovery

Linux mounts a read-only SquashFS root from [Compact SD](bpi-r3-hardware.md#compact-sd) on BPI-R3, a separate disk in the [direct boot lab](testing.md#build-the-guests) or the selected slot on [installed EFI systems](firmware.md#boot-and-update-rules). Temporary files in `/run` and `/tmp` disappear on reboot. Confirmed settings and persistent lease data live on the separate `/state` partition.

On the wired router the network controller owns the active network and confirmed settings. The manager can restart while forwarding continues. DNS uses DHCP lease information to answer local questions even when the WAN is down.

The Linux controller checks for changes and confirmations in separate [wired](../apps/network/router.mbt) and [wireless](../apps/network/wireless.mbt) loops. They wait 200 ms and 500 ms respectively between passes, even with no browser connected. Processing and service activation add to those waits. HTTP 202 acknowledges delivery to the [inbox](../services/router/requests.mbt). Check the active settings to see what took effect. The controller checks the trial identity and the original monotonic deadline before saving. A confirmation at or after the deadline is too late.

During a LAN address change the controller keeps the last confirmed configuration. The operator reconnects at the new address and confirms before the deadline. If the deadline expires, the controller restores the previous configuration even with the browser closed.

[Verification](development.md#verification-inventory) covers selected decisions with MoonBit Prove. Independent clients check that the running device actually restores access.
