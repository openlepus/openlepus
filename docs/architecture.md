# Architecture

OpenLepus OS runs a local management service alongside a separate network controller. Closing a browser or restarting the manager leaves forwarding active. Pre-boot recovery runs independently of Linux.

## Runtime boundaries

| Component | Responsibility |
| --- | --- |
| [Init](../apps/init/) | Mount kernel filesystems, supervise the dashboard service, handle serial commands and enforce the system trial deadline. |
| [Network controller](../apps/network/) | Own interfaces, forwarding, daemon configuration and persistent network settings. The virtual lab also runs the upstream and client roles from this executable. |
| [Manager](../apps/manager/) | Serve the local dashboard, validate requests, publish subscriptions and handle system updates. |
| [Dashboard](../apps/dashboard/) | Render live readings and manage forms, reconnects, transfers and local chart history in Wasm-GC. |
| [Model](../libs/model/) | Share typed messages, configuration validation, translations, service state and media formats. |
| [Services](../services/) | Collect Linux readings and coordinate subscribers through one on-demand feed. |
| [Rescue](../apps/rescue/) | Expose diagnostics before Linux starts and install or repair supported virtual media. |
| [Platform](../platform/) | Provide Linux file manifests, kernel configuration, boot commands and freestanding firmware adapters. |

The Linux manager generates HTML, CSS and SVG from [typed components](../apps/manager/internal/dashboard/). The browser loads its local Wasm-GC application through a small [JavaScript bridge](../apps/dashboard/public/bridge.js). The [Rescue page builder](../apps/manager/rescue_pages/) renders recovery pages ahead of time so the firmware can serve them from memory.

## Live data

The [metrics package](../services/metrics/) reads Linux kernel counters. A [feed](../services/feed/) starts collecting on demand with a default interval of one second. Each subscriber selects topics over a single WebSocket. A snapshot establishes the current revision. Updates carry changes and a heartbeat signals liveness. A failed sample is distinct from a numeric zero.

The browser keeps up to 15 minutes of memory readings with at most one real reading per second. Charts offer one, five and fifteen minute windows. A disconnect creates a gap. A changed host, a backwards clock or a decrease in uptime resets history. Memory is counted in bytes and displayed in binary units. Uptime is measured in seconds.

## Local network

The isolated lab connects three ARM64 guests. An upstream serves a controlled HTTP origin, the router forwards and translates traffic, and a client obtains an address and DNS through DHCP. The router also hosts two simulated radios. The station runs in its own network namespace.

The [wired adapter](../apps/network/wired.mbt) manages nftables, dnsmasq and nginx. DHCP and DNS are provided by dnsmasq. The [radio adapter](../apps/network/radio.mbt) manages hostapd and the simulated station. Wired LAN management uses HTTPS. The [reverse proxy](../platform/linux/admin.conf) terminates TLS and passes requests to the loopback manager. Wireless and upstream peers do not receive management access.

The controller keeps confirmed settings on a separate filesystem. The manager passes validated trial requests to the controller. Confirm wired changes at the new management address before the deadline. Wireless and wired trials have independent state. The controller restores unconfirmed changes after 30 seconds, even if the page reloads.

## System storage

The direct U-Boot image keeps network settings in `/state` and user files in `/data`. On a factory reset, the [network controller](../apps/network/router.mbt) removes saved wired and wireless settings before applying defaults. It leaves device identity, user files and system slots intact. The EFI image uses a boot partition in place of the data partition.

## Streaming updates

On the direct U-Boot image, [pre-boot Rescue](../apps/rescue/installer/stream.mbt) and the [Linux manager](../apps/manager/internal/dashboard/stream.mbt) accept the same signed `.olup` package. The browser previews the header and sends the file. The device chooses the destination slot. A [shared verifier](../libs/model/rescue/stream.mbt) checks each block against the signed manifest and returns its offset within the slot. Rescue reuses an upload buffer, and the [HTTPS proxy](../platform/linux/admin.conf) forwards the request body as it arrives.

An initial installation requires an approved blank disk or a matching interrupted installation. Repair and upgrade target the inactive slot. Both paths read back the kernel and initramfs and verify their hashes before updating the boot records. A one-shot boot request lets the router try the new system while retaining the confirmed slot. See [firmware and recovery](firmware.md) for the disk layouts and test procedures.
