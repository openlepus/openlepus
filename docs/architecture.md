# Architecture

OpenLepus OS runs a local management service alongside a separate network controller. The [device control plane](control-plane.md) owns trials, observations and targeted repairs. Closing a browser or restarting the manager leaves forwarding active. Pre-boot recovery runs independently of Linux.

## Service integration

Use [Ports and Adapters](https://alistair.cockburn.us/hexagonal-architecture/) to keep dependencies pointing toward the domain. Keep contracts simple (KISS). The [reconciler](../services/control/reconcile.mbt) illustrates the Open–Closed Principle. A new health check supplies observation and repair functions without changing the scheduler.

Evaluate existing packages before implementing a protocol. Check licenses, dependencies, target support and resource costs. Prefer an embeddable library with a stable API. Keep [FFI](https://docs.moonbitlang.com/en/latest/language/ffi.html) bindings small and document ownership and lifetimes. When a service needs its own process, prefer its documented control API. Confine CLI calls, generated files and output parsing to the platform adapter.

## Runtime boundaries

| Component | Responsibility |
| --- | --- |
| [Init](../apps/init/) | Mount kernel filesystems, supervise the dashboard and network processes independently and enforce the system trial deadline on installed images. Only development builds handle serial commands. |
| [Network controller](../apps/network/) | Own interfaces, forwarding, daemon configuration and persistent network settings. The lab executable also supports upstream and client roles. |
| [Manager](../apps/manager/) | Serve local assets, check incoming HTTP requests, translate service outcomes and carry subscriptions over WebSocket. |
| [Dashboard](../apps/dashboard/) | Render live readings and manage forms, reconnects, transfers and local chart history in Wasm-GC. |
| [Model](../libs/model/) | Share configuration, validation, public state and media formats. A separate [UI package](../libs/model/ui/) maps those types to display text and elements. |
| [Services](../services/) | Admit configuration changes, coordinate repairs, verify and write updates, collect readings and coordinate subscribers through one on-demand feed. |
| [Rescue](../apps/rescue/) | Expose diagnostics before Linux starts and install or repair supported virtual media. |
| [Platform](../platform/) | Provide Linux file manifests, kernel configuration, boot commands and freestanding firmware adapters. |

[Init](../apps/init/main.mbt) brings up loopback before launching the network owner and supervising the [Web manager](../apps/manager/guest/) as `/router`. The manager can bind independently of LAN and radio setup. Restarting it tests management recovery. Interrupting the network owner exercises a different failure path. See [what the dashboard can verify](control-plane.md#what-the-dashboard-can-verify).

The [wired device](testing.md#wired-device) starts `/network`. Its [board configuration](../apps/network/board.mbt) assigns the two Ethernet roles explicitly, selects direct boot and reports an absent radio. The lab starts `/lab`, identifies ports by fixture MAC, and supplies the simulated radio, controlled DNS record and radio forwarding rules. Both entry points use the same wired controller. Initial activation, rollback and scoped repairs keep the selected board policy.

The [page builder](../apps/manager/build_pages/) renders [typed HTML, CSS and SVG components](../apps/manager/internal/pages/) on the build host. It emits one page per [supported locale](i18n.md#current-support) for each profile (read-only guest, router and system), one shared stylesheet and a file list for the initramfs. The guest manager selects the profile at startup. The host demo renders its read-only pages once at startup. Neither path embeds device readings or saved settings.

The browser loads its local Wasm-GC application through a small [JavaScript bridge](../apps/dashboard/public/bridge.js). The [Rescue page builder](../apps/manager/rescue_pages/) renders recovery pages ahead of time so the firmware can serve them from memory.

Keep startup policy, [slot selection](../platform/efi/loader/boot.mbt), [installation order](../apps/rescue/installer/install.mbt) and update validation in MoonBit. Use C for [Linux process and signal handling](../apps/init/linux.c), [UEFI services](../platform/efi/loader/platform.c), [lwIP callbacks](../platform/efi/rescue/network.c) and U-Boot integration. Keep memory ownership and bounds checks at the interface that accesses the raw buffer or device.

## Router startup

The [network owner](../apps/network/router.mbt) uses a directed acyclic graph (DAG) for [wired activation](../apps/network/wired.mbt). Each arrow is a prerequisite. A task group waits for all required work and cancels its remaining tasks on failure.

```mermaid
flowchart TD
    Ports[Identify WAN and LAN] --> Setup[Validate settings and disable forwarding]
    State[Mount state and finish any reset] --> Settings[Select confirmed settings or defaults] --> Setup
    Setup --> WAN[Bring up WAN port] --> Route[Apply static route or leave WAN unnumbered]
    Setup --> LAN[LAN address] --> Local[LAN and input policy ready]
    Setup --> Policy[Install packet policy] --> Local
    Local --> DNS[DHCP and DNS] --> Ready[Publish wired settings and checkpoint]
    Local --> HTTPS[HTTPS proxy] --> Ready
    Local --> Forward[Enable forwarding] --> Ready
    Route --> Forward
    Ready --> Lease[Acquire and renew WAN lease in DHCP mode]
    Ready --> Radio[Radio discovery and station]
    Ready --> Gateway[Gateway probes]
    Ready --> Data[Mount user data on U-Boot]
```

The first owner starts with fresh interfaces. A [replacement owner](control-plane.md#controller-interruption) checks existing mounts and reuses the port, listener and address cleanup used for rollback. Each port drops its old addresses before receiving its replacement. A failed activation cannot publish a new trial. The [ordering tests](../apps/network/startup_wbtest.mbt) hold back dependencies and inject failure without relying on wall-clock speed.

The [WAN client](../apps/network/wan_client.mbt) starts discovery after wired readiness. Each BusyBox udhcpc process has its own pipe for [lease events](../apps/network/wan_events.mbt). Only the network owner can apply them. A callback from a retired client has no path into a new client's pipe. The separate LAN peer and simulated station still configure their own interfaces.

Give a new task only the prerequisites it needs. Keep optional work and external replies out of the path to [wired readiness](testing.md#router-startup). Independent processes can use different cores. MoonBit tasks can overlap I/O on one core. CPU work, storage contention and additional required dependencies can still increase startup time. Measure the affected milestone on both single- and multi-core guests.

## Live data

The [reactive Web guide](reactivity.md) explains how services publish state, how pages select subscriptions and how the browser handles command replies, gaps and reconnection. Pre-boot Rescue uses the same current-state model with a small server-sent event stream. Both surfaces follow the [Web interface guidelines](interface.md).

The [metrics package](../services/metrics/) reads Linux kernel counters. A [feed](../services/feed/) starts collecting on demand with a default interval of one second. Each subscriber selects topics over a single WebSocket. A snapshot establishes the current revision. Updates carry changes and a heartbeat signals liveness. A failed sample is distinct from a numeric zero.

The network owner [publishes public records](../services/router/state.mbt) independently of browser demand. Changes wake subscribed network readers between ticks. A separate [private progress record](../services/router/progress.mbt) lets the manager check the owner when collecting a reading or admitting a change. The [reactive client](../apps/dashboard/readings.mbt) uses [mizchi/signals](https://mooncakes.io/docs/mizchi/signals) to update each card only when its inputs change.

The network overview shows the last minute of [WAN rates](reactivity.md#wan-rates). On the router dashboard, the browser subscribes to memory readings when the operator opens System resources. It keeps up to 15 minutes of memory history with one, five and fifteen minute views. Interruptions leave gaps. Memory is counted in bytes and displayed in binary units. Uptime is measured in seconds.

## Local network

The isolated lab connects three ARM64 guests. An upstream serves a controlled HTTP origin, the router forwards and translates traffic, and a client obtains an address and DNS through DHCP. The router also hosts two simulated radios. The station runs in its own network namespace.

The [wired adapter](../apps/network/wired.mbt) sets addresses and starts nginx. The [forwarding adapter](../apps/network/forwarding.mbt) manages its own nftables table. The [DHCP and DNS adapter](../apps/network/dns.mbt) runs a separate dnsmasq instance per local subnet. The [radio adapter](../apps/network/radio.mbt) manages hostapd and the simulated station. Wired LAN management uses HTTPS. The [reverse proxy](../platform/linux/admin.conf) terminates TLS and passes requests to the loopback manager. Wireless and upstream peers do not receive management access.

The controller keeps confirmed settings on a separate filesystem. The manager passes validated trial requests to the controller. Confirm wired changes at the new management address before the deadline. Wireless and wired trials have independent state. The controller restores unconfirmed changes after 30 seconds, even if the page reloads.

## System storage

[LepusFS](lepusfs.md) starts with a [fixed-block design](lepusfs.md#fixed-block-baseline) inspired by SquashFS. The first goal is to validate a MoonBit reader on a read-only disk in ARM64 QEMU. Keep the [multi-call workload](lepusfs.md#executables-and-roles) constant when measuring the baseline. Use the results to decide whether to test [startup prefetch or RAM backing](lepusfs.md#image-backing) and changes to file layout. Current firmware still boots an initramfs.

The direct U-Boot image keeps network settings in `/state` and user files in `/data`. On a factory reset, [board initialization](../apps/network/board.mbt) removes saved wired and wireless settings before applying defaults. It leaves device identity, user files and system slots intact. The EFI image uses a boot partition in place of the data partition.

## Streaming updates

On the direct U-Boot image, [pre-boot Rescue](../apps/rescue/installer/stream.mbt) and the [Linux firmware service](../services/firmware/stream.mbt) accept the same signed `.olup` package. The browser previews the header and sends the file. The device chooses the destination slot. A [shared verifier](../libs/model/rescue/stream.mbt) checks each block against the signed manifest and returns its offset within the slot. Rescue reuses an upload buffer, and the [HTTPS proxy](../platform/linux/admin.conf) forwards the request body as it arrives.

An initial installation requires an approved blank disk or a matching interrupted installation. Repair and upgrade target the inactive slot. Both paths read back the kernel and initramfs and verify their hashes before updating the boot records. A one-shot boot request lets the router try the new system while retaining the confirmed slot. See [firmware and recovery](firmware.md) for the disk layouts and test procedures.
