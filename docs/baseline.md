# Device behavior at the feature freeze baseline

This inventory describes [main at 3e78bce](https://github.com/openlepus/openlepus/tree/3e78bced87998a4bf1fc824d317c434a98ca9060) (20 December 2026). It records observable behavior for comparison. It does not certify a release. Use the pinned tree for historical comparisons, especially when reading links to files that have since changed.

- [Which tasks must work without an open page?](#device-tasks-and-evidence)
- [Which image or runtime provides a capability?](#capabilities-by-profile)
- [What must survive a refactor?](#observable-contracts)
- [Which responsibilities could be reduced or shared?](#scope-review)
- [Which historical paths still have consumers?](#historical-implementations)
- [What has actually been exercised?](#verification-record)

See the [first wired release review](first-release.md) for current scope and
[measurements](freeze-measurements.md) for the later comparison revision.

## Device tasks and evidence

Start with the device outcome. Check the corresponding view separately. These are comparison cases for future changes. The [verification record](#verification-record) identifies the runs actually completed.

| Task | Independent check | What the UI projects |
| --- | --- | --- |
| Get connected offline | Boot fresh media without WAN or trusted UTC. A wired client obtains a lease, resolves a local name and reaches the management address. | Direct HTTPS access and setup work without Internet access. |
| Stay connected through WAN loss | Close the dashboard. Expire the WAN lease, repeat local DHCP and DNS transactions, then verify forwarding through the replacement upstream from a downstream client. | A new snapshot distinguishes local service from gateway and upstream failures. A lease alone cannot establish that a client is online. |
| Recover from a bad change | Activate a different LAN address. Close the page, restart the manager and let the original deadline expire. Check the confirmed address returns. In a separate run confirm the matching trial in time. | Reconnect at the active address. The view follows the device's trial ID and deadline without resubmitting the change. |
| Recover before Linux starts | Reach the independent Rescue path. Check a refused write and unchanged media. Test authorized repair separately on provisioned EFI with disposable media. | The page should show only capabilities and observations supplied by that boot path. See [known deviations](#known-deviations). |

The [WAN outage walkthrough](testing.md#demonstrate-a-wan-outage) illustrates the second case using synthetic data. The [host viewer](development.md#read-only-demo) exercises uptime and memory display only. Neither supplies evidence of packet forwarding or rollback.

## Capabilities by profile

Select the boot path, board, image and entry point before comparing behavior. A package can be compiled for a target without having a user-facing entry point. A physical board and its emulated counterpart require separate results.

| Target or profile | Available operation and positive case | Boundary or negative case | Evidence |
| --- | --- | --- | --- |
| Standalone Linux on ARM64 `virt` | Boot a fresh wired image, obtain a LAN lease, resolve its local name and open the HTTPS dashboard. Settings live on `/dev/vda`. | No simulated radio, test identity, interactive UART or dnsmasq fallback. A missing settings mount must never redirect writes to the root directory. | [Archive and client](../tests/e2e/host/lan/embedded_lan_test.mbt), [storage faults](../tests/e2e/host/routing/) |
| BPI-R3 Linux on TF | The default emulator uses the wired device path. The hardware profile uses [board init](../apps/init/board/main.mbt), selects native services, defaults a fresh WAN to DHCP and keeps production UART log-only. State uses `/dev/mmcblk0p8`. | Reject provider overrides. A hardware-profile image run in QEMU cannot establish physical port mapping, watchdog reset or recovery after power loss. | [LAN](../tests/e2e/host/bpi_r3/lan_test.mbt), [WAN](../tests/e2e/host/bpi_r3/native_wan_test.mbt), [UART](../tests/e2e/host/bpi_r3/production_uart_test.mbt), [watchdog](../tests/e2e/host/bpi_r3/watchdog_test.mbt) |
| Installed Linux on virtual media | [Installed init](../apps/init/installed/) starts native wired services. Identify the provisioned ports, retain identity across updates and restore confirmed settings from `/dev/vda2`. | No simulated WLAN on the device. The default console only emits logs. | [Factory, update and fallback tests](../tests/e2e/host/firmware/) |
| Opt-in Linux maintenance and development | Hardware native maintenance and the experimental [installed variants](firmware.md#installed-maintenance-profile) add local diagnostics. Installed development and maintenance use distinct builds and catalogs. | On demo images, press Enter for direct access. A shell-free update still supports Web management. Removing a link alone leaves compiled code in the ELF. | [Native UART](../tests/e2e/host/bpi_r3/native_shell_test.mbt), [installed profiles](../tests/e2e/host/firmware/installed_maintenance_test.mbt) |
| Linux comparison lab | Independent upstream and client guests exercise forwarding, DHCP, DNS and hostapd with a simulated station. The explicit `direct-lab-reference` retains installed radio and reset tests. | Fixture MACs, fault hooks, simulated radios and reference providers stay in the lab. Physical Wi-Fi remains [separate](https://github.com/openlepus/openlepus/issues/15). | [Provider matrix](service-providers.md), [lab builder](../tools/image.mbtx) |
| Browser and host demo | English and Simplified Chinese pages use Wasm-GC, typed validation and device snapshots. The host demo reads local host metrics. | Browser validation cannot authorize a write. Read-only demo data and a connected WebSocket cannot establish router health. | [Dashboard](../apps/dashboard/), [host demo](development.md#read-only-demo), [browser tests](../tests/e2e/browser/dashboard/dashboard_test.mbt) |
| UEFI Web Rescue | `rescue.efi` serves diagnostics at a fixed address over SNP and lwIP. It can inspect media through Block I/O. Optional DHCP grants four volatile leases for up to 60 seconds without a gateway. Optional local DNS requires DHCP and answers for `rescue.test` over UDP and TCP. | No upstream forwarding or Linux lease import. Default firmware refuses installation. Survival of media loss requires an independent way to load Rescue. | [DHCP](../tests/e2e/host/rescue/rescue_dhcp_test.mbt), [DNS](../tests/e2e/host/rescue/rescue_dns_test.mbt), [media](../tests/e2e/host/firmware/media_test.mbt) |
| Provisioned UEFI Rescue on supported virtual media | Install on verified blank media, resume an interrupted installation with the matching package, or repair the inactive slot. | Reject incompatible media, a wrong receipt, invalid authorization or an invalid package. A probe supplies evidence only and grants no write access. | [Installer](../apps/rescue/installer/), [offline and browser repair](firmware.md#offline-installation-and-browser-repair) |
| Standalone U-Boot on emulated BPI-R3 | `go` starts `rescue.bin`. The [standalone ABI](../platform/uboot/standalone_abi.h) supplies raw Ethernet, time and console callbacks to the shared Rescue server. | Fixed IP and read-only HTTP. No block I/O, installation, DHCP server or DNS service on this path. Verify unchanged media and rejected writes separately from EFI fallback. | [Standalone procedure](testing.md#verify-standalone-u-boot-rescue-in-qemu), [test](../tests/e2e/host/bpi_r3/rescue_test.mbt) |

**Interpret missing functionality carefully.** U-Boot lacks a block port. Unprovisioned UEFI deliberately disables writes. The Linux [media probe](../services/media_probe/) samples the installed virtual system disk through **Check system disk (read-only)** in the system panel or `status media` on maintenance consoles. Only the 145 MiB Direct EFI layout is recognized. The larger legacy disk reports an unsupported layout. Standalone and TF profiles have no supported installation disk for this check. An authorization failure, a missing disk, a read error and a successfully observed unsupported layout each convey different information. Preserve these distinctions when comparing results. A familiar command name promises only the subset below.

## Observable contracts

### Network and recovery

| Operation | Behavior to preserve | Failure or replacement |
| --- | --- | --- |
| Initial access | [Generic defaults](../libs/model/settings.mbt) use LAN `10.42.0.1/24`, pool `.100` through `.150` and static WAN. [Board policy](../apps/network/board.mbt) can select DHCP for fresh settings. Use the device setup card locally with no upstream or accurate UTC. | Saved settings take precedence. WAN acquisition cannot block first LAN access. Confirm the reachable address after a LAN change. |
| WAN and forwarding | Static IPv4 or the controller's [native DHCP client](../apps/network/wan_client.mbt) supplies the address, gateway and resolver selection. Linux applies forwarding, NAT and [nftables policy](../apps/network/forwarding.mbt). | Exercise renewal, rebinding, NAK, expiry and upstream replacement. Remove expired WAN state while retaining LAN service. Check forwarding with a downstream client. |
| LAN DHCPv4 | One server per active subnet. Validate pool and reservations, check conflicts, checkpoint before reply and recover the same provider's leases. | Preserve `/state/dhcp-lan.v1` and its initialization marker. Keep configured reservations separate. Test restart, stale probes and failed writes. No cross-provider migration. |
| DNS | Lease-derived names remain local. Forward other eligible questions over UDP or TCP using the configured upstreams. Replacement invalidates the old resolver generation. | Test a silent resolver, stale lease answers and independent local responses. [Linux bounds](../apps/daemons/dnsd/server/server.mbt) include 32 in-flight operations, 48 UDP tasks and 16 TCP clients. Firmware has [two TCP slots](../platform/efi/rescue/dns.c). |
| Network trial | The controller owns intent. Wired and lab radio trials have separate 30 s windows. Match the current trial ID and persist only before expiry. An equal timestamp selects rollback. | A manager restart preserves forwarding and the original trial. A controller restart discards old requests and restores confirmed state, potentially interrupting forwarding. A surviving `.prev` takes precedence on interrupted saves. See [recovery rules](control-plane.md#intent-trials-and-observations). |
| Time and liveness | The [NTP observer](../apps/daemons/ntpd/) probes up to four WAN option 42 sources. BPI-R3 PID 1 checks supervisor progress before feeding the [watchdog](service-management.md#bpi-r3-watchdog). | An observer reading cannot certify clock synchronization. Clock adjustment and LAN replies belong to an [isolated test](time.md). A watchdog feed cannot establish DHCP or DNS health. |

### Linux entry points and permissions

The [image builder](../tools/image.mbtx) expands the selected catalog into the archive. Inspect the generated links and the actual inode groups. A source manifest alone omits generated names.

- `/init` and `/sbin/init` name PID 1. A second file, `/sbin/lepus`, has six [production service links](../apps/network/command_catalog/production/hardlinks.list) under `/sbin`. PID 1 supervises `network` and `manager`. The controller supervises `httpd`, `dhcpd`, `dnsd` and `ntpd` in separate processes.
- The selector chooses a handler. The [launch checks](../services/linux/roles/) independently validate executable identity, arguments, parent, privilege and ownership. A rejected generated service candidate returns 64. Reject retired WAN callback markers even when only one is present.
- [Maintenance](../apps/network/command_catalog/maintenance/hardlinks.list) and [development](../apps/network/command_catalog/development/hardlinks.list) add `/bin/lsh` and the same 17 diagnostic commands at this revision. The native [Shell](../services/shell/README.md) limits input to 1,024 bytes, keeps 32 history entries and ends an idle session after 15 minutes. It has no external program execution, quoting or expansion.

| Installed diagnostic names | Supported subset | Limits or negative case |
| --- | --- | --- |
| `help`, `version`, `status`, `uptime`, `free`, `ps` | No arguments. Report the module version, boot seconds, memory in bytes and RSS in KiB where applicable. | A missing observation is unknown. Never publish full process arguments. |
| `status media` | Sample the installed system disk without writing. The command accepts no path. | Missing, inaccessible, unavailable or unreadable media return 1. A successful classification does not verify image contents or certify an empty disk. |
| `df`, `ls`, `cat`, `tail`, `dmesg` | `df` accepts an optional absolute path. `ls` lists only `/proc`. Reads use the [six allowed sources](../services/diagnostics/files.mbt). | At most 256 names, 64 KiB per allowed file, 20 tail lines and 256 KiB of kernel log. Reject private paths. |
| `ip`, `ss`, `ping`, `nslookup` | Read-only `ip link/addr/route/neigh`, socket listeners and bound UDP sockets, one numeric IPv4 echo or A/AAAA lookup with optional numeric server. | No network mutation. A probe timeout differs from an unavailable socket. Echo deadline 2 s, lookup 3 s per query with TCP fallback on truncation. |
| `logs`, `/sbin/service status` | Bounded journals and scoped process and health observations. Other diagnostic links live under `/bin`. | Missing controller context cannot imply health. No restart command in this catalog. |

For the [diagnostic handlers](../services/diagnostics/command.mbt), success returns 0, execution errors or no reply return 1 and invalid arguments return 2. Check the [typed observation contracts](../services/diagnostics/README.md) independently of terminal formatting.

### Browser, events and writes

- **Management** uses HTTPS on the LAN. [HTTP policy](../apps/daemons/httpd/protocol/policy.mbt) validates requests and sends typed calls to the manager over a Unix socket without a login challenge. The [exchange](../apps/daemons/httpd/protocol/exchange.mbt) allows 10 s for the head and 3 s for the connection to the manager. The browser cannot bypass the [device change gate](../services/router/gate.mbt).
- **Readings** use [`/api/v1/ws`](../libs/model/protocol.mbt) and the [topic codec](../libs/model/messages.mbt). Keep `system.hostname`, `system.uptime`, `system.memory`, `network.status` and `system.maintenance`. A snapshot establishes the revision. Updates carry changes. Missing revisions require resubscription. A heartbeat, journal or progress frame cannot restore write permission. The shared [feed](reactivity.md) samples on demand at 1 s by default with a 500 ms network read timeout.
- **Health** distinguishes transport availability, controller progress, service checks, gateway replies and upstream results. Only a current owner permits changes. Keep `deadline`, `trial_id`, `setup_lan`, `uplink`, `leases`, `health`, `storage` and `evidence` consistent with the [network snapshot](../libs/model/protocol.mbt). Uptime uses boot seconds. A lease alone cannot establish current connectivity. Missing evidence stays unknown. Reconnect from a snapshot without replaying writes.
- **Requests** use the [POST paths](../libs/model/admin.mbt) under `/api/v1/`. Wired and wireless use `config`, `confirm`, `wireless` and `wireless/confirm`. Installed system actions use `update`, `update/confirm`, `restart` and `reset`. [System state](../libs/model/system.mbt) uses `/api/v1/system`. Check the target, active trial, storage and ownership before accepting a change. Keep credentials and private request contents off the feed.
- **Web Rescue** serves [HTTP routes](../apps/rescue/server/route.mbt) before Linux. The Chinese and English pages use `/` and `/en`. Each `/events` SSE update carries the complete [media and operation stage](../libs/model/rescue/events.mbt). Check unverified media through `/check` or `/en/check`. Only a permitted operation accepts `/install` or `/repair`, with an authorization code, matching origin, content constraints and package verification. [Limits](../libs/model/rescue/timing.mbt) include 8 s for ordinary requests, 120 s for uploads and 15 s for stalled event clients.

### Storage and boot layouts

Keep volatile requests, progress, resolver lists and PID files in `/run`. Preserve the [settings, lease and user storage boundaries](architecture.md#mounts-and-writes). Installed reset clears network settings while keeping identity, system slots and direct-layout user data. Leave an unmountable data partition untouched.

| Installed path on ARM64 `virt` | Durable contract | Fallback |
| --- | --- | --- |
| Direct EFI, 145 MiB | `/dev/vda1` is data. A signed `.olup` manifest describes ordered 128 KiB blocks. The upload cap is 48 MiB. | Independently loaded Rescue can diagnose missing media and a provisioned build can repair an inactive slot. |
| Legacy EFI, 193 MiB | Partition 1 holds EFI boot files. The [legacy updater](../services/firmware/legacy.mbt) checks a complete signed `.olst` through an external verifier. | Linux recovery slot R depends on this disk. Losing the disk loses R. |

Both [layouts](firmware.md#boot-and-update-rules) reserve sectors 8 and 9 for the confirmed slot and one-shot trial request. A and B each occupy 48 MiB. Only the inactive system slot receives an update. The 90 s system confirmation deadline is independent of network trials. Neither virtual layout describes the BPI-R3 TF partition map.

## Scope review

OpenLepus has no released customer installations. The first release targets fresh media; historical development accounts, clients and saved formats do not create a backward-compatibility requirement. Preserve the [observable contracts](#observable-contracts) needed by the selected release profile, including current-version restart, trial rollback and recovery. Protocol interoperability and independent lab peers remain required. A development fixture alone does not establish a supported upgrade path.

The inventory below describes remaining implementations, not a promise to ship every historical profile. Treat a missing operation, duplicated policy and duplicated packaging as different problems.

| Disposition | Evidence at this revision | Boundary for a change |
| --- | --- | --- |
| Keep outside the product | The [five DHCP and DNS combinations](service-providers.md) and [Plan D layouts](service-management.md#plan-d-experiment) isolate provider and process costs. Production already uses native services. | Keep independent peers and named failure cases. No operator-facing provider selector, migration between lease stores or firmware parity is required. |
| Avoid new state | [Gateway status](../services/router/snapshot.mbt) leaves Internet reachability unverified. A reservation expresses intent, a lease grants an address and a station observation expires. | Preserve each source and timestamp. A derived summary needs no additional writer. Do not infer Internet access, durable client identity or per-device traffic from these facts. |
| Review default startup | The [wired controller](../apps/network/wired.mbt) starts the [NTP observer](../apps/daemons/ntpd/worker.mbt). Clock adjustment and LAN replies require a test fixture. The [feed](../libs/model/protocol.mbt) has no clock quality topic. | Before limiting it to experiments, inventory consumers and compare startup, idle work, supervision, image links, WAN renewal and offline recovery. Keep protocol tests and a way to restore the profile. |
| Consolidate declarations | The [development](../apps/network/command_catalog/development/hardlinks.list) and [maintenance](../apps/network/command_catalog/maintenance/hardlinks.list) link lists are identical. The builds are separate. | Share command membership where it matches. Verify packaged links, parent, privileges, credentials and update compatibility independently before combining artifacts. Keep production shell-free. |
| Review policy scope | [Wired forwarding](../apps/network/forwarding.mbt) uses `allow_http` for outbound LAN TCP port 80. The [settings codec](../libs/model/settings.mbt) requires it. It does not enable HTTP management. | Preserve the control until an owner can inspect and reverse a retained deny rule. Any retirement needs migration and rollback checks for both values, including actual forwarded packets. |
| Review legacy media | Direct EFI and Linux recovery slot R have different boot dependencies and update formats. | The legacy format has no customer migration obligation. Check which recovery scenarios remain necessary in the selected profile, including independent loading after disk loss, repair and rollback between its own A/B slots. |

### What to share and what to keep separate

- First setup and later edits use the [wired trial](control-plane.md#wired-ipv4-changes). Preserve the interrupted-first-save marker. Wired and wireless use the same [expiry decision](../libs/model/service/trial.mbt) with separate IDs, deadlines and activation checks. System slot confirmation has a different owner.
- DHCP owns allocation. DNS consumes changes to local names. Keep independent worker recovery and reject observations from a retired [role and generation](../libs/model/service/listener.mbt).
- A device owns its operations even when nobody subscribes. A client can request optional samples, maintain drafts and display localized results. Compare stable codes, public arguments, progress and device state. The fixed language pairs in current browser fixtures describe existing coverage. They do not require duplicating each OS check per language.
- The [catalogue](../libs/model/ui/i18n.mbt), [page builder](../apps/manager/build_pages/main.mbt) and [Rescue routes](../apps/rescue/server/route.mbt) still encode two language choices. Offline resource bundles are a presentation design goal. A useful acceptance case is adding a test locale through data alone and checking selection, fallback and one parameterized result.

## Historical implementations

A removal candidate needs a named current consumer check. Compare the generated interfaces, packaged files and observable behavior. First check whether an operator still needs the behavior. Historical consumers do not require a migration layer before the first release. Preserve required recovery behavior when consolidating implementations. Introduce a shared interface only when callers agree on semantics, ownership and failure handling.

| Disposition | Path and remaining consumers | What would justify removal or consolidation |
| --- | --- | --- |
| **First removal candidate** | [`shell.requested`](../services/shell/session.mbt) duplicates selector recognition. MoonBit reference lookup found nine references, all in [editor tests](../services/shell/editor_wbtest.mbt). PID 1 starts `/bin/lsh` through the live dispatcher. | Check external users of the exported symbol. Move the positive and negative assertions to the actual entry points, including callback markers and login names. Remove the helper and its export together if unused. |
| **Consolidate** | [Maintenance selection](../apps/network/providers/command_entry.mbt) repeats basename parsing and callback checks in the [shared selector](../apps/network/provider_runtime/commands.mbt). Only maintenance translates the old `lepus shell` alias here. | Use the existing common selector for the overlapping cases. Keep alias policy explicit. Test the three catalogs and login rejection separately. Avoid introducing another platform interface. |
| **Historical alias** | The transitional `lepus shell` alias is documented and covered by selector tests. [PID 1](../apps/init/main.mbt) already launches `/bin/lsh` directly. The login spelling `-lsh` is a separate case. | No customer scripts require the alias. Keep direct and login invocation, exit and re-entry tests when removing it. Removing this alias need not change the Shell capability. |
| **Narrow by profile** | The [production entry](../apps/network/providers_production/main.mbt) falls through to the [shared runtime](../apps/network/provider_runtime/runtime.mbt), which still selects diagnostics. The [legacy serial test](../tests/e2e/host/bpi_r3/interactive_test.mbt) exercises `/sbin/lepus help`, `version` and other commands. | Separate diagnostic fallback from role admission. Test unsupported production names, direct links and the retained serial profile. Removing fallback globally would break a current consumer. |
| **Retire after replacement** | [BusyBox serial rescue](../platform/linux/serial-rescue.list) provides an alternate console, recovery tools and comparison observations. Native `lsh` supplies a limited command set. | Demonstrate the required recovery tasks, exit, re-entry and independent process inspection on the replacement. Retire the old image, builder switches and tests together. Reproducing every applet is unnecessary. |
| **Isolate** | [Separate daemon builds and legacy wired startup](../tools/image.mbtx) still serve the watchdog fixture and lab. The [six layout controls](../tests/service-layouts/README.md) compare process ownership. Real provider tests also use the prefixed `single` entry. | Keep them out of native device packaging. Drop a build target only after naming an equivalent independent supervision or failure test. Synthetic workers establish process behavior only. |
| **Isolate** | [dnsmasq comparison profiles](service-providers.md), BusyBox clients, [Rescue udhcpc peer](../apps/network/rescue_client.mbt), simulated radio and `direct-lab-reference` provide independent protocol or regression checks. | Remove a duplicate scenario when the replacement observes the same client outcome and failure modes. Keep the last independent peer. A native WAN client does not replace a downstream test client. |
| **Historical boot naming and layout** | [Direct EFI](../platform/efi/rescue/boot.c) passes `OPENLEPUS_BOOT=uboot`. The [Linux boot model](../libs/model/boot.mbt) still reads it. Legacy EFI also retains slot R, the OLST reader and verifier. | No installed customer images require either spelling or format. A marker change must update its current producer and reader together. Layout retirement must preserve the recovery operations selected for the product. |
| **Historical snapshot support** | `online` is explicitly retained for v1 readers in [the model](../libs/model/protocol.mbt). `storage` and `evidence` are optional; the current [Linux producer](../services/router/snapshot.mbt) supplies both. | No released clients require the old field. Check current callers when removing it. Missing evidence caused by unavailable observations still differs from a negative observation; keep disabled actions and unknown readings accurate. |
| **Keep separate** | [Linux HTTPS](../apps/daemons/httpd/), [firmware HTTP](../apps/rescue/server/), WebSocket and SSE have different authentication, buffering, lifecycle and update rules. Plan D remains experimental. | Share a policy only when fixtures show the same inputs and results. Do not force firmware to implement Linux sockets, processes, persistent leases or a general shell. |

### Known deviations

Treat the following as regression cases. Reproducing an incorrect result in a baseline does not make it part of the compatibility contract.

- [WAN acquisition](../libs/model/service/dhcp/client_state.mbt) can remain on a silent selected server. [The adapter](../apps/network/wan_client.mbt) unwraps client construction after a weaker MAC check. [Lease publication](https://github.com/openlepus/openlepus/blob/3e78bce/apps/network/native_wan_event.mbt) can lose subsecond precision. A 60 s lease starting at 990 ms should remain valid until 60,990 ms.
- [Resolver replacement](../apps/daemons/dnsd/worker.mbt) invalidates stale answers. Check [task retirement](../apps/daemons/dnsd/server/exchange.mbt) separately without sending another query.
- The [Rescue page](https://github.com/openlepus/openlepus/blob/3e78bced87998a4bf1fc824d317c434a98ca9060/apps/manager/internal/pages/rescue.mbt) embeds firmware and network labels. The [standalone adapter](../platform/uboot/runtime.c) can yield an unsupported-layout message without reading a disk. The current fallback test accepts that heading.
- A passing proof of [trial choice](../libs/model/service/trial.mbt) leaves the restored payload to tests. The [Rescue DNS contract](../libs/model/rescue/timing.mbt) permits an unconstrained `Expired` branch. Check both early and late expiry against concrete times.

## Verification record

### Build and interface measurements

The [baseline workspace](https://github.com/openlepus/openlepus/blob/3e78bce/moon.work) had seven members. The two Rescue modules and test modules have separate build contexts. The pinned tree has 99 tracked `moon.pkg` files and 94 tracked `pkg.generated.mbti` files across product and test directories. Compare the exported signatures for touched packages against this revision. File counts alone cannot detect a broken interface.

| Boundary | Dependencies to inspect |
| --- | --- |
| [Shared model](../libs/model/moon.pkg) | Core strings, UTF-8 and JSON at the root. Keep UI and OS dependencies outside protocol decisions. |
| [Linux controller](../apps/network/moon.pkg) | Model, router, control, Linux roles, ports and DHCP transport, metrics, netlink and Async. [Provider runtime](../apps/network/provider_runtime/moon.pkg) also imports diagnostic adapters. |
| [Dashboard](../apps/dashboard/moon.pkg) and [feed](../services/feed/moon.pkg) | Wasm-GC browser bindings and reactive state on the client, model and metrics in the service. |
| [Firmware server](../apps/rescue/server/moon.pkg) | HTTP parser, ASCII codec and Rescue model. Verify the native callbacks through the separate firmware build. |

A local x86-64 Linux build used the [pinned nightly](development.md#moonbit-nightly), Clang 23, cached cross-toolchain packages and an existing Linux 6.18.67 ARM64 kernel. A fresh device userspace build took 231 s and archive assembly took 8.6 s. These are single-run observations. The kernel and emulator build times are excluded. Provisioning can vary between archives.

| Local ARM64 device build output | Bytes |
| --- | ---: |
| Standalone `device/boot.cpio` including private provisioning | 8,515,072 |
| `device-init` | 142,248 |
| `lepus` production | 4,643,848 |
| `lepus-maintenance` | 4,748,592 |
| `lepus-development` | 4,748,704 |
| Release dashboard Wasm-GC module | 331,453 |

The three service binaries are alternative outputs. Only one goes into a given native image. The [device build plan](../tools/build.mbtx) also produced standalone DHCP, DNS and NTP executables totaling 2,291,864 bytes. The native archive excludes these files. Moving them to fixture builds could simplify the build without reducing this image's size. Keep bootable images and setup cards private. For a recovery rehearsal use a separate disposable settings disk and the matching known-good image and card. Reboot the previous image with its own disk if verification fails. Never overwrite the original board medium to reproduce this test.

### Evidence by environment

| Environment | Result and scope |
| --- | --- |
| Local host | LLVM and Wasm-GC checking passed. Six package target declarations still warn across network, three command catalogs and two Shell catalogs. All five registry checks, 61 focused LLVM tests and 11 [browser checks](../tests/e2e/browser/ui/interface_test.mbt) covering WAN expiry, network observations and DNS in both locales passed. Z3 4.13.3 proved 11 goals in six packages. |
| Local QEMU `virt` | [Embedded LAN](../tests/e2e/host/lan/embedded_lan_test.mbt) passed in 14.1 s with QEMU 10.0.13 and Chrome 159. A socket-only DHCP peer acquired a lease and resolved its hostname. A second boot reused the settings disk, signed in over loopback HTTPS and displayed the original lease. The test also inspected hard links and BusyBox absence. |
| [Host CI](https://github.com/openlepus/openlepus/actions/runs/50617703604/job/156188106422) | Passed on the pinned revision. The combined LLVM and Wasm-GC test and coverage step took 145 s. The default service and browser build step took 69 s. These jobs use different inputs from the local cross build. |
| [Native provider guest](https://github.com/openlepus/openlepus/actions/runs/50617703619/job/156189154648) | Passed with the [native suite selection](../.github/workflows/guest.yml). Includes [WAN renewal and resolver replacement](../tests/e2e/host/routing/browser_test.mbt), [manager replacement and lease events](../tests/e2e/host/lan/lease_events_test.mbt), [reboot](../tests/e2e/host/lan/lan_reboot_test.mbt) and [interrupted trials](../tests/e2e/host/routing/). |
| Other [ARM64 jobs](https://github.com/openlepus/openlepus/actions/runs/50617703619) | The [BPI-R3 emulator](https://github.com/openlepus/openlepus/actions/runs/50617703619/job/156189154440), [direct boot and installed profiles](https://github.com/openlepus/openlepus/actions/runs/50617703619/job/156189154653), [Rescue](https://github.com/openlepus/openlepus/actions/runs/50617703619/job/156189154672), media and install jobs passed. The BPI-R3 same-card test selects EFI. It does not qualify the standalone U-Boot path. |
| Physical board | Earlier Linux boot evidence exists. No physical rerun for this snapshot. Keep [offline wired first access](https://github.com/openlepus/openlepus/issues/13), cold restart, power loss, hardware watchdog and [physical Rescue](https://github.com/openlepus/openlepus/issues/14) separate. |

The [demonstration](testing.md#demonstrate-a-wan-outage) shows how to interpret the interface. Only client exchanges establish service continuity. A host preview, a simulated feed, a guest and a physical board answer different questions.
