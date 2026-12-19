# Clock synchronization and LAN time service

This is a design assessment of `c0155cc`, before the [first Linux implementation](#first-implementation-linux-only). L2 in the private Roadmap owns router synchronization and time quality. L2.1 consumes that quality to offer optional LAN time service. First wired access, forwarding, local DNS, settings recovery and Web Rescue must work without accurate wall time.

## Current evidence

| Area | Source review | Consequence |
| --- | --- | --- |
| Upstream client | [PID 1](../apps/init/main.mbt), the [WAN client](../apps/network/wan_client.mbt) and [image manifests](../platform/linux/network.list) have no configured NTP client or clock adjustment owner. BusyBox is present for networking, but no NTP applet is launched. | Router synchronization is planned work. The presence of a utility does not establish a running service. |
| WAN time discovery | The WAN client requests DHCP options 1, 3, 6 and 51. Its [callback](../apps/network/wan_events.mbt) consumes addresses, routes, resolvers and lease duration. | No upstream NTP source is obtained from DHCP option 42. Define source configuration and replacement policy in L2. |
| Linux elapsed time | [Clock](../services/linux/clock.mbt) exposes `CLOCK_MONOTONIC` and `CLOCK_BOOTTIME` in milliseconds. [PID 1](../apps/init/linux.mbt) uses the former. [Controller uptime](../services/metrics/metrics.mbt) comes from `/proc/uptime`. Native DHCP and DNS use boot time. | Preserve these clock domains, units and suspend behavior when adding wall-clock adjustment. |
| Wall time and leases | [Lease reports](../services/router/lease_source.mbt) use `@env.now()` to project native boot deadlines into display timestamps. [DHCP recovery](service-providers.md#lease-recovery-and-reservations) retains boot identity and remaining lifetime. | An epoch value is not synchronization evidence. Preserve the conservative cross-boot lease policy until a separately reviewed change qualifies elapsed time across boots. |
| Published state | The [shared protocol](../libs/model/protocol.mbt) has uptime, network and maintenance topics. It carries no clock source, synchronization state, source age or error estimate. | There is no existing time-quality API for `ntpd` to consume. |
| Browser labels | The [browser bridge](../apps/dashboard/public/bridge.js) uses `Date.now()` and `Intl.DateTimeFormat`. | Browser time labels cannot establish the router's time or synchronization status. |
| Firmware | The [Rescue pump](../platform/efi/rescue/network.c) derives elapsed time from the ARM counter. There is no upstream synchronization or published UTC quality. | Keep firmware recovery independent. LAN NTP is initially a Linux target. |

No running-router clock correction, time accuracy, RTC retention or physical-board drift was measured for this assessment. A plausible boot date from firmware, an RTC or an emulator must not establish synchronization.

## Timer prerequisite

The [pinned SDK](../.github/actions/setup-moonbit/action.yml) uses Core `1.0.0-rc2+5c9cb3262-nightly`. In that source, native `async/internal/event_loop/event_loop.mbt` implements `now()` through `@env.now()`, which returns milliseconds since the Unix epoch. `async/internal/event_loop/timer.mbt` builds expiry from that value, and the event loop compares it with the current value before waking timers. The ARM64 [build adaptation](../tools/build.mbtx) does not replace this clock.

Thus a protocol's boot-time expiry can be correct while its scheduled timeout or cancellation is affected by a wall-clock step. Treat this as a prerequisite for enabling automatic adjustment. Review and qualify the timer strategy on the pinned runtime, including an already blocked wait. Select a runtime correction or a platform timer adapter during L2 implementation. Do not assume another boot-time check alone wakes a delayed task.

Use disposable guests to verify forward and backward wall-clock steps with a silent DNS upstream, a partial TCP request, an HTTP upload and active trials. Measure cancellation, capacity recovery, lease expiry and continued management against an independent elapsed clock. Keep the existing deadlines. This assessment records the source finding without claiming a demonstrated runtime failure.

## Ownership and data flow

```mermaid
flowchart LR
    Upstream[Configured upstream sources] --> Client[Upstream synchronization owner]
    Client --> Platform[Linux clock adjustment]
    Client --> Quality[Typed time quality snapshot]
    Quality --> Feed[Management feed]
    Quality --> Core[Sans-I/O NTP server core]
    Platform --> Samples[Receive and transmit time samples]
    Samples --> Core
    LAN[Selected LAN clients] <--> Adapter[ntpd Linux adapter]
    Adapter <--> Core
```

Choose one privileged writer of the Linux system clock in L2. Give it typed configuration, bounded source discovery, retry and cancellation, and an observable lifecycle. It runs independently of browser subscriptions. The network controller supplies WAN and resolver changes and supervises service ownership. Replacing an upstream source fences the previous instance's late results. LAN `ntpd` reads clock samples and quality and needs no authority to adjust the clock.

Publish quality through a typed service interface, with a process transport chosen at implementation time. Reuse the snapshot and event feed for display. A manager restart must not interrupt synchronization or erase its observations. Process readiness, a successful upstream transaction, clock synchronization and permission to serve time are distinct observations.

The proposed quality contract contains the following information. Exact types and wire fields remain implementation work.

| Information | Meaning |
| --- | --- |
| Identity | Current boot, publisher instance, observation sequence and a clock revision that changes on discontinuity or invalidation. Reject old or partial observations. |
| State | Unknown, acquiring, synchronized, holdover or unsynchronized, with a reason. A failed observation is unavailable state. |
| Source | Selected upstream reference and protocol, with its authentication or trust policy. |
| Server quality | The router's effective stratum, leap status, reference identifier and instant, accumulated root delay and root dispersion in seconds, and local timestamp precision. Include the upstream hop and local uncertainty when deriving these values. |
| Sampling | A related UTC and boot-time sample, the boot time of the last accepted synchronization, and any clock correction in progress. Derive age from elapsed time within this boot. |
| Quality | Estimated error in seconds, its growth during holdover, and the policy limits that determine whether LAN service is allowed. Represent missing estimates explicitly. |

Cold boot starts with unknown quality. A stored timestamp may help bootstrap, but cannot restore a previous boot's synchronized state. Loss of the publisher, stale data, an unexplained clock change or an invalid source makes service ineligible. After an upstream outage, continue in holdover only while an established error estimate grows within a documented bound. Without a qualified drift bound, stop claiming synchronized service. Choose numerical limits from the target and measured behavior during L2, then verify them before enabling L2.1.

A time zone changes display only. Keep protocol time in UTC, deadlines in their existing elapsed clock domains, and event ordering tied to boot identity and sequence. Display source age, clock quality and corrections in the existing feed in English and Simplified Chinese. Preserve event order across backward corrections and show when a wall timestamp is unknown.

## LAN ntpd boundary

Keep `ntpd` as an independent package and process under the network controller, following the `httpd`, `dnsd` and `dhcpd` naming and multi-call entry point established by [the daemon refactor](https://github.com/openlepus/openlepus/pull/169). Give each selected subnet its own scope and ownership. The listener defaults to disabled. Disabling it does not stop upstream synchronization. Qualify independent restart and permission boundaries with clients.

Evaluate reusable MoonBit Sans-I/O implementations before selecting a codec or engine. The core receives bounded datagrams, receive and transmit timestamps, elapsed time and a quality snapshot. It validates client requests and returns a typed reply decision. The adapter owns UDP, interface binding, time sampling, rate limits and cancellation. Revalidate clock revision and quality before transmission. Discard a response if a correction or source invalidation makes its timestamps inconsistent.

Start with ordinary NTPv4 client/server exchanges on UDP port 123. Specify supported versions and extension handling, timestamp conversion and the 2036 era boundary in the protocol cases. Report unsynchronized state correctly, or remain unavailable under a documented policy. Never publish the router as a primary reference merely because its system clock can be read. Derive stratum, leap status, reference time and error fields from the synchronization owner. [RFC 5905](https://www.rfc-editor.org/rfc/rfc5905.html) defines these wire semantics. Apply [RFC 8633](https://www.rfc-editor.org/rfc/rfc8633.html) when choosing source, access and overload policies.

An optional DHCP advertisement uses [option 42](https://www.rfc-editor.org/rfc/rfc2132.html#section-8.3) on the selected LAN. Coordinate it with the configured listener and test new leases and renewals after enable, disable and address changes. During a source outage, clients still need correct NTP synchronization status. DHCP advertisement alone provides no quality guarantee.

Public time service, firmware NTP, hardware timestamping and high-precision targets need separate qualification. Source authentication and NTS support remain an explicit L2 provider decision, including bootstrap when the device date is unknown. This assessment selects no dependency or upstream provider.

## Delivery order and acceptance

| Work | Required result |
| --- | --- |
| L2 timer qualification | Bound existing I/O waits and cancellation during clock steps, with forwarding, local HTTP and DNS still available. |
| L2 upstream synchronization | Establish one clock writer, source replacement and recovery, a typed quality snapshot, explicit bootstrap and adjustment policy, and clock-independent event ordering. |
| L2.1 LAN service | Consume L2 quality, default to disabled, implement and test the Sans-I/O core and Linux adapter, then verify independent clients and optional DHCP advertisement. |

Before enabling the LAN feature, use a controlled upstream and an independent NTP client on an isolated guest network. Check cold boot, source loss and return, holdover expiry, forward and backward steps, malformed traffic, overload, source replacement, publisher and worker restart, reboot, DHCP renewal and simultaneous configuration trials. Assert response timestamps and quality fields at the client. Confirm unsolicited WAN access cannot reach the listener. Preserve the DHCP, DNS, HTTPS and recovery checks. Core cases should run without sockets or sleeps on LLVM and Wasm-GC. Accuracy and drift claims require measurement on each supported physical target. Never adjust the host clock for these checks.

## First implementation (Linux only)

The `ntpd` role ships as an observation-only worker in standalone and multi-call images. It probes WAN sources without adjusting the system clock or listening for LAN requests. UEFI Web Rescue is unchanged.

| Piece | Location | Behavior |
| --- | --- | --- |
| Protocol core | [libs/model/service/ntp](../libs/model/service/ntp/) | NTPv4 base header parse/encode, four-timestamp measurement, quality derivation, server reply decision and a per-source token bucket. No sockets, no clock reads, no sleeps. |
| Clock adapter | [Linux clocks](../services/linux/clock.mbt) and [test writer](../apps/network/ntp_fixture/linux.c) | Product images read realtime and boot time. Only the test executable links the one-shot slew adapter. |
| Daemon | [apps/daemons/ntpd](../apps/daemons/ntpd/) | Polls the source set. The isolated test slews residuals within 128 ms and never steps the running system clock. LAN replies require a measured residual within 1 ms and eligible quality. |
| Role wiring | [services/linux/roles](../services/linux/roles/) | `Ntp` is a provider worker under the controller, root with `NoNewPrivs`, one lifetime lock and `/run/ntp.pid`. It is not a Plan D fixture and is not published over the PID 1 intent channel. |
| Source discovery | [apps/network/ntp.mbt](../apps/network/ntp.mbt) | The WAN client requests DHCP option 42 and the controller publishes at most four addresses to `/run/wan.ntp`. No public pool and no static fallback. |
| LAN access | [Input policy](../apps/network/forwarding.mbt) | The router adds no UDP 123 rule. Only the disposable guest enables the listener on a guest-local address. |

The standalone and multi-call workers accept only observation mode. The [test command](../apps/network/ntp_fixture/) requires the dedicated guest boot marker and supplies the adjustment callback. The controller cannot enable it through settings or a marker file. Timer qualification, separate clock and LAN service privileges and the quality contract must precede enabling either feature on routers.

The isolated test uses the following adjustment policy. Runtime steps are disabled. A residual within 128 ms can request a one-shot slew. Only an exchange measuring a residual within 1 ms can authorize LAN service; requesting a slew does not establish convergence. A larger residual leaves the clock unsynchronized and unchanged. In particular, an invalid cold-boot date cannot yet be bootstrapped by this implementation. These thresholds are conservative policy limits, not measured target accuracy.

Option 42 persists until renewal replaces it or its accepted lease becomes invalid. Each atomic `/run/wan.ntp` publication starts with a `revision=` line containing a boot-time nanosecond sample and publisher PID, followed by the address lines. Reusing an address after replacement creates a new publication. The worker checks that identity after each probe and before using quality for a LAN reply. Activation clears the previous WAN publication. An individual source failure permits other sources and later polling to continue. The controller independently repairs an exited worker; process readiness does not imply clock synchronization.

Holdover expires after at most one day or when accumulated dispersion exceeds one second. Oscillator growth still uses an assumed 15 ppm; target drift measurements and qualification remain prerequisites for treating this experimental clock as a trusted source. Root delay accumulates the full upstream round trip. Initial uncertainty, source age and dispersion limits remain separate from the process readiness handshake.

The core runs on LLVM and Wasm-GC; host regression cases cover board launch arguments, quiet DHCP ticks, publication replacement, source failure and refill timing. The separate-executable device image packages `lepus-ntpd`, and the multi-call image imports the same daemon. The provider guest tests independently observe and restart the multi-call clock process while DHCP and DNS remain usable.

The [isolated ARM64 clock test](testing.md#ntp-correction-and-independent-client) also runs the ordinary observer first, then a fixture with the same daemon, a controlled reference and a separate BusyBox NTP client. A local trial measured positive residual convergence from +8.00 ms to +0.48 ms and negative convergence from -11.52 ms to +0.76 ms against `CLOCK_MONOTONIC_RAW`. BusyBox accepted stratum-3 replies after both adjustments. Every observed reply's advertised root distance covered the measured error. Source revocation stopped replies; a 500 ms offset left the clock unsynchronized without stepping it. These guest-local UDP measurements establish correction and client interoperability, not physical accuracy or cross-guest LAN delivery.

Cross-guest time delivery and access filtering, timer-across-step qualification, a persisted bootstrap seed, target drift measurements and clock-quality publication to the management feed remain pending. This is partial L2/L2.1 work and does not satisfy their complete acceptance criteria.
