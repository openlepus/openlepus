# Linux service management

A manager restart must leave the network owner, active settings, trial ticket and rollback deadline intact. Only the controller changes network intent. A supervisor can replace an exited process without acquiring the controller's right to change settings.

## Target: one OpenLepus service and command executable

All OpenLepus Linux services and maintenance commands are delivered through one multi-call ELF. Give each service role, including the control plane and network controller, and each maintenance command its own hard-link name. Dispatch by `argv[0]`, so a service is invoked by its own name, such as `httpd` or `dhcpd`, without a `lepus` prefix. Each service role remains a separate process with its own lifecycle and isolation; sharing an executable does not combine services into one process. The CLI and optional maintenance shell call the same typed capabilities as Web and never serve as dependencies of controllers or daemons. Production may omit the shell while retaining all device operations and recovery through Web.

The hardware production and opt-in maintenance images build separate variants of that ELF; each image installs only its own variant. The production variant excludes the maintenance shell and its command catalog from its package dependencies, rather than relying on omission of the `lsh` link alone. Both variants use the same service runtime and admission checks.

Do not publish or ship separate OpenLepus daemon executables such as `lepus-dhcpd`, `lepus-dnsd` or `lepus-ntpd`. Existing standalone builds and images below are transition and test baselines, not the release target. Isolated lab reference fixtures can remain outside production, development and maintenance device images. Keep PID 1 and pre-boot Web Rescue independent as described in [P2](https://github.com/openlepus/openlepus/issues/17); they are not additional published daemon commands.

A hard-link name only selects a role or command: it does not authenticate the caller or grant privileges. Validate the allowed entry path, backing file identity, role-specific arguments, parent process, privileges and lock ownership before starting a service. Resolve executable identity by device and inode where hard links are expected; do not weaken ownership checks merely because names share an ELF. Keep WAN callback markers isolated from both diagnostic and service dispatch. Changes to service names must update PID 1, controller supervision, recovery and their tests together.

The retained third-party nftables utility is installed as `/sbin/nft`; its dynamic loader and shared libraries remain in their ABI locations. It is a separate executable while the firewall adapter still depends on it, and is not one of the OpenLepus ELF's hard links.

The optional maintenance terminal remains an interactive process after authentication. Its own entry is a hard link to the shared executable, and its commands do not require a `lepus` prefix. A hard link selects an applet but does not itself read or dispatch an interactive command line. An explicit legacy `lepus <role>` entry can remain only during migration; the target does not depend on it.

Migration is incomplete until every supported production, development and maintenance device image uses the shared executable, no separate OpenLepus daemon binary is published, and BusyBox and its runtime dependencies are removed. Verify each image and role independently rather than inferring completion from the hardware profile alone.

## Current images

The [standalone wired image](testing.md#standalone-wired-image), [default BPI-R3 emulator image](testing.md#boot-from-a-virtual-microsd-card), hardware variants and [installed virtual device](firmware.md#choose-a-boot-path) each use one multi-call ELF for the manager, controller, [HTTPS worker](#https-worker), DHCP, DNS and the [experimental NTP observer](time.md#first-implementation-linux-only). PID 1 supervises the manager and controller. The controller starts and monitors the four workers. The [comparison lab](testing.md#compare-lan-roles) defaults to combined dnsmasq for DHCP and DNS.

These device builds use `/init` for PID 1, `/sbin/network` for the controller and `/sbin/manager` for the local manager. The [installed maintenance and development profiles](firmware.md#installed-maintenance-profile) select their own catalogs at build time. The network lab and the explicit `direct-lab-reference` firmware fixture retain `/lab` and `/router`. PID 1 launches the controller with `NoNewPrivs`. The controller runs HTTPS as a separate process and reconciles the [LAN services](service-providers.md). PID 1 reaps adopted children.

[Pre-boot Web Rescue](architecture.md#service-targets) owns its own event pump. It can use a portable service core with explicit time, state and transport capabilities even if Linux cannot boot. Keep process roles, Unix sockets, child retry policy and the dashboard out of that build. A Linux recovery slot follows the Linux rules.

The [shared PID 1 policy](../apps/init/main.mbt) requires a read-only `board` manifest for direct boots and `installed` for installed systems and the Linux recovery slot. Only the [hardware entry](../apps/init/board/main.mbt) sets the DHCP WAN default. The kernel-required `/init` is a hard link to `/sbin/init`. PID 1 rejects provider overrides and starts `/sbin/network` and `/sbin/manager` with `NoNewPrivs`. The controller owns separate `/sbin/httpd`, `/sbin/dhcpd`, `/sbin/dnsd` and `/sbin/ntpd` processes. All six entries are generated hard links to the same ELF. A manager restart preserves the five other PIDs. The `single` selector remains part of the isolated comparison fixtures.

On installed Linux, an accepted restart, reset or signed update closes the write gate before the manager sends its receipt. When PID 1 first observes the restart marker, it [allows 250 ms](../apps/init/supervisor.mbt) for the reply to leave the device. The supervisor continues to reap children and check the watchdog. Repeated wakes, process replacement and disconnected readers cannot extend the interval. An expired, unconfirmed boot trial still takes priority. If the response is lost, read back the boot slot and confirmation state after reconnecting. Never resubmit a write based on a missing reply.

## BPI-R3 watchdog

The direct [device init](../apps/init/device/) and [hardware board init](../apps/init/board/) check the first device-tree compatible string after mounting the kernel filesystems. On `bananapi,bpi-r3`, PID 1 opens `/dev/watchdog0` before starting either child. The [Linux adapter](../apps/init/linux.c) verifies `mtk-wdt`, disables the pretimeout interrupt and checks the actual 30-second timeout and zero pretimeout. The MT7986 supports 2–31 seconds per hardware period. The descriptor is close-on-exec. There is no extra watchdog daemon, feeder thread or dependency on WAN, DNS or a browser.

The [supervision loop](../apps/init/main.mbt) reaps children, attempts due restarts and checks stop deadlines before the [watchdog](../apps/init/watchdog.mbt) can feed. It checks progress every five seconds on the monotonic clock. The wait ends at the earliest child or watchdog deadline. A completed pass can feed even while a child is backing off. A progress sample ten seconds old or older suppresses the feed until a fresh sample arrives. A blocked PID 1 cannot feed at all. Thirty seconds after the last successful feed the timer can reset the board. This protects system supervision. Each worker still needs its own health checks and local recovery.

The SD boot path starts protection in Linux userspace, without a bootloader descriptor handoff. A missing device leaves ordinary supervision running with a diagnostic. Opening can already start the countdown, so a configuration failure first attempts to disarm the timer. If disarming fails, PID 1 retains the descriptor and attempts a keepalive every second under the same progress rule. A failed keepalive is reported and retried at the next deadline. The descriptor stays open through filesystem sync. The Linux MTK driver stops the timer on orderly reboot or poweroff.

The [fault-injection regression](testing.md#bpi-r3-watchdog-recovery) verifies this path in the emulator. Physical reset behavior, repeated boot failures, slow storage and interrupted updates remain part of [board qualification](https://github.com/openlepus/openlepus/issues/183).

## Shared service executable with real LAN DHCP

The wired [provider check](../tests/service-layouts/providers.test.mjs) boots an opt-in initramfs. The independent init starts `/sbin/lepus network` and `/sbin/lepus manager`. The controller starts `/sbin/lepus httpd LAN_IP`, the experimental `ntpd` role and the selected `dhcpd` and `dnsd` roles from the same executable. Each worker gets a fixed PID file. The independent observer checks the NTP observer's executable, parent, PID and permissions and can interrupt it while the client continues DHCP and DNS. A marked WAN callback cannot enter a worker role. No simulated service worker is linked into this executable.

| Role | Parent | Identity and limits |
| --- | --- | --- |
| Network and manager | PID 1 | Root with `NoNewPrivs`. One process and lifetime lock per role. |
| Real DHCP | Network | Root with `NoNewPrivs` for privileged LAN sockets. One LAN lock, up to four concurrent address checks and one writer for [persistent leases](service-providers.md#lease-recovery-and-reservations) and replies. The worker exits with its parent. |
| Real DNS | Network | Root with `NoNewPrivs` for port 53 and volatile state. One worker owns both UDP and TCP. It exits with its parent. |
| NTP observer (`ntpd`) | Network | Root with `NoNewPrivs`, one lifetime lock and `/run/ntp.pid`. It probes DHCP option 42 sources without adjusting time or binding a listener. It exits with its parent. |
| [HTTPS worker](#https-worker) | Network | The `httpd` role binds the active LAN on port 443 and loads the device identity. It drops supplementary groups and runs as `nobody` with `NoNewPrivs` before reporting readiness. It exits with its parent. |
| Reference provider | Started by network | A single-role dnsmasq process when the other role is under test. The `native` wired image includes the dnsmasq executable but runs both OpenLepus workers and no dnsmasq process. |

The [DHCP](service-providers.md#moonbit-lan-dhcp) and [DNS](service-providers.md#moonbit-dns) workers currently also build as isolated standalone comparisons. These are test fixtures, not release artifacts. This check establishes executable sharing and client service. Full supervision by PID 1, narrower worker privileges, controller takeover and loss of the service file need separate qualification.

### HTTPS worker

In every Linux router image, the [controller](../apps/network/wired.mbt) launches the manager executable with `httpd` and the active LAN address. The [role check](../services/linux/roles/httpd.mbt) verifies the executable, controller, launch context and lifetime lock. After loading the device credentials and binding port 443, the worker switches to UID and GID 65534 and arms its parent-death signal again. The controller waits for a readiness message and verifies `/run/https.pid` without opening a test connection.

The controller replaces the listener when applying or reverting a wired trial. Its [health check](control-plane.md) restarts a missing worker. Restarting the local manager leaves the listener running. A failed connection to the manager returns HTTP 502. A response that has already started cannot be replaced with a new error.

The [HTTPS worker](../apps/daemons/httpd/) accepts up to 32 simultaneous connections. It uses [moontls](https://github.com/moonbitstack/moontls) for TLS 1.2 and 1.3 and [moonhttp](https://github.com/moonbitstack/moonhttp) to parse HTTP/1.1 and HTTP/2. ALPN prefers `h2` and keeps `http/1.1` available for older clients. A client without ALPN uses HTTP/1.1. The worker checks the sign-in form against the provisioned SHA-512-crypt record. It keeps sessions in memory and returns a host-only HTTPS cookie. On later requests it checks the session before sending a [typed request](../apps/daemons/httpd/protocol/message.mbt) over a dedicated [Unix stream](../apps/daemons/httpd/channel/). The root manager listens on `/run/lepus-web.sock` with up to 64 handlers. The worker supplies the bound LAN address separately from the browser Host and Origin. The manager checks the origin and retains the device change gate. The HTTPS worker handles sign-in and sign-out itself. Passwords and session cookies stay in that process. See [Linux management sign-in](testing.md#linux-management-sign-in) for client behavior and timeouts.

The [multiplexer](../apps/daemons/httpd/proxy/http2.mbt) admits up to 16 streams per connection and 32 across the worker. Each stream has a 65,535-byte receive window. The connection has twice that allowance so one stalled upload leaves room for other requests. The header list budget is 16 KiB. A partial frame or header section must finish within ten seconds, including continuations. Slow output has a separate write deadline. Cancelling one stream leaves the connection writer in charge of frames already queued.

A read-only [selection](reactivity.md#read-only-event-subscription) is limited to 4 KiB. On HTTP/2, the worker reserves at most ten live observations per connection and twenty across the process. An accepted `Observe` reply starts a sequence of UTF-8 records, each prefixed by a four-byte big-endian length and limited to 128 KiB. The worker encodes each record as an SSE message. HTTP/1.1 uses a finite `Poll` reply. Only a completed successful batch can keep that connection open for a new independently authenticated request with its own manager channel. A reused connection waits up to ten seconds for the first byte, then at most ten seconds for the whole header.

The worker holds small requests until the stream ends. It can forward a signed upload incrementally, withholding the final byte until a valid end with the declared length. Trailers are rejected. A reset, GOAWAY or disconnect can interrupt an operation after submission. Read back device state before acting again. The worker never resubmits a change.

Both peers verify credentials, a live peer process descriptor and the PID holding a role-specific record lock in the root-controlled run directory. The worker publishes its bound address before dropping privileges. The manager checks the worker again after reading the bounded request header. Other services running as nobody cannot authenticate by UID alone. A manager restart can reclaim a stale socket under the manager lock. Existing connections end and the dashboard resubscribes from a fresh snapshot. Neither side retries a write.

The version 1 envelope starts with `OL`, the version and operation bytes and a big-endian 32-bit metadata length. The metadata carries the body length and six length-prefixed UTF-8 fields. A reply carries the status and selected response fields. Both endpoints reject an unknown version. Keep the worker and manager from the same image together on update or rollback. The standalone demos continue to accept HTTP directly.

The worker accepts GET and POST, requires a fixed length for uploads and rejects chunked request bodies. The body limit is 8 KiB, or 48 MiB for a firmware update. The [relay](../apps/daemons/httpd/proxy/relay.mbt) streams the upload and stops forwarding it when the manager returns an early response.

### Scoped network service restart

The controller can replace the LAN DNS or DHCP worker in a split layout after confirming the previous instance has exited. The maintenance commands are `service restart lan-dnsd` and `service restart lan-dhcpd`; the authenticated Web diagnostics card presents the same choices after an explicit refresh and confirmation. Both interfaces use the same typed client. A combined provider cannot be restarted as one logical role, and an active settings trial or incomplete storage recovery makes the action unavailable.

For the LAN HTTPS listener use `service restart httpd`. For the experimental time observer use `service restart ntpd`. Restarting the observer does not establish clock synchronization. These actions are also available from diagnostics when the controller has a live instance. It checks the retained process handle and role identity, waits for exit and publishes a new generation after the replacement's startup handshake.

The controller owns a root-only Unix socket, checks kernel peer credentials, bounds messages and idle peers, and serializes the operation with its reconciliation loop. Web requires HTTPS proxy authentication and a verified management channel, plus a same-origin JSON request. Owner generation and role epoch detect stale reviews; neither is a credential. After losing an acknowledgement the client queries the original operation without resending the command. This also lets the browser check the result after the HTTPS listener disconnects it. If the owner no longer has a matching result, the outcome is unknown. Check current service health before submitting a new operation after an unknown result.

The controller holds the root-only cross-process change lease while replacing a worker. Firmware operations hold the same lease for their full write or transition, so a CLI request cannot bypass the manager's in-process change gate. A competing operation returns busy; an unsafe or unavailable lock fails closed. After acquiring the lease, the controller rechecks system trial and restart state before changing a worker.

### Web manager restart

On native device and installed images, choose **Check restartable services** in Network diagnostics, then **Restart Web manager** and confirm. The local maintenance command is `service restart manager`. The console contacts PID 1 directly, so the manager need not be responsive. The controller remains responsible for network settings, leases and trial deadlines. The page disables review during a wired trial or a gap in observations.

PID 1 checks the kernel credentials, boot session and reviewed manager generation. It holds the change lease across replacement to exclude firmware writes, settings submissions and competing restarts. A pending system trial, recovery slot or pending shutdown prevents admission. PID 1 signals the current manager, waits for its exit and starts the same launch plan. A power request during retirement takes precedence over relaunch.

Only the supervised replacement can acknowledge readiness once the private management listener is bound. The browser can lose its connection during replacement. It checks the original operation through a read-only result request and never resubmits the change. PID 1 retains one result and releases the lease after readiness or a ten-second timeout. If the result is unknown, check management and network health before starting another review.

### Network controller restart

On native device and installed images choose **Restart network controller** after refreshing Network diagnostics, or use `service restart network` in the maintenance console. This interrupts networking and the HTTPS session while the controller restores confirmed settings and its dependent workers. The Web manager remains running. The page checks the same operation after reconnection.

PID 1 holds the change lease while asking the current controller whether its wired and wireless settings are settled. A queued change, confirmation, active trial or incomplete storage recovery prevents replacement. A missing controller reply within one second also prevents replacement. PID 1 checks the responding process and reviewed generation again, waits for the old controller to exit and requires the replacement to report wired routing readiness. Verify client connectivity and any optional radio separately.

Wireless scopes and physical-board qualification remain tracked in [#225](https://github.com/openlepus/openlepus/issues/225).

## Plan D experiment

Plan D tests direct supervision by a separate `/init` (PID 1). Five foreground processes map the same service executable, each with a different role, PID and address space. The [role matrix](../tests/service-layouts/README.md#role-matrix) varies the executable map and the parent of the two fixtures independently. Only `single-init` selects both parts of Plan D. All six experiments use the same real management and networking workload. **DHCP and DNS roles are synthetic** and only advance private counters. They never own a listener, publish health, allocate an address or write a lease.

### Launch contract

[Dispatch](../services/linux/roles/dispatch.mbt) accepts an exact executable path and one role argument. The [HTTPS worker](#https-worker) also requires a LAN address. The read-only image selector, allowed roles, parent, executable identity and launch context must agree before the service opens its resources. Each role claims a distinct lifetime lock. All five processes inherit `NoNewPrivs`. The fixtures clear supplementary groups, switch to their assigned UID and GID and arm a parent-death signal.

| Role | Prerequisites | Identity and limits |
| --- | --- | --- |
| Network controller | PID 1, loopback, explicit WAN and LAN assignment | Root for link and policy changes. One controller session, one writer of intent. |
| Manager | PID 1 and a root-controlled `/run` for the Unix socket | Root for existing private request and storage paths. One manager. Its listener can start before routing. |
| HTTPS worker | Network controller, active LAN address and device credentials | UID and GID 65534 after bind. One LAN listener sharing the manager executable. |
| DHCP fixture | Wired readiness and current LAN enablement | UID and GID 65532. One instance on the LAN, one progress counter. |
| DNS fixture | Wired readiness and current LAN enablement | UID and GID 65533. Independent instance and progress counter. |

The native WAN client runs in the network controller and closes its sockets when the session ends. Retired WAN callback invocations and both complete and partial callback markers are rejected before service selection.

### Ownership and retirement

In the three `-init` layouts, PID 1 creates a private, one-way sequenced socket pair for each controller launch. It hands only that controller the sender on descriptor 3. The admitted controller seals the descriptor against subsequent exec. A new controller gets a fresh channel. Neither the manager nor an observer can issue worker launches.

1. After wired readiness the controller publishes one [typed intent](../services/linux/roles/intent.mbt) per fixture. Each fixed 24-byte message identifies a LAN role, positive generation and enablement. The supervisor owns executable selection. A failed publication ends the controller session.
2. PID 1 accepts only a strictly newer generation per role and session. It drains up to 16 frames per pass, yields to signals and waits, and postpones starts until the queue is empty. A malformed frame or closed channel retires both workers.
3. Disable or replacement cancels pending retries. Send TERM to a live retiring child, escalate to KILL after two seconds and wait for its exact PID. A timeout alone never releases ownership. Start a replacement only after reaping.
4. For an unexpected exit retry the current generation after 2, 4 and then at most 8 seconds. Ten seconds of service resets the delay. Retire both workers when the owner exits. Drain surviving direct children before launching a new owner or completing shutdown.

The controller-parent layouts use [one supervised task per fixture](../apps/network/internal/supervisor/controller.mbt) with the same retry schedule. The controller waits for each foreground child. Its death ends those workers through the parent-death signal. PID 1 reaps orphans.

The private observer can ask the experimental controller to change fixture intent. Each action belongs to that controller session. A new controller discards any leftover action and enables both fixtures at generation one on readiness. An intentional fixture disable has no durable meaning. Confirmed network settings and trial recovery follow the [device control plane](control-plane.md).

## Review and rollback

Compare a packaging change only with a run using the same supervisor, providers, assets, kernel, CPU count and workload. Separate network readiness, manager availability, observed role membership and first successful forwarding. Record cold boot, reboot and isolated role restarts separately. Follow the [reproduction guide](../tests/service-layouts/README.md#reproduce) for signing, measurements and rollback.

Record any change to a role's scope, privileges, limits, prerequisites, retry owner or target support in its Issue and PR. Update this contract, the role matrix and matching regression checks together. Switching the supported image requires its own review with real providers. The current controls leave ordinary wired, lab and firmware packaging available.
