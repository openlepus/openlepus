# Linux network service providers

The [standalone wired device](testing.md#standalone-wired-image) and [emulated BPI-R3](testing.md#boot-from-a-virtual-microsd-card) use the OpenLepus DHCPv4 server and DNS forwarder from first boot. Their initramfs contains no dnsmasq and accepts no profile override.

The profiles below apply only to [isolated Linux comparisons](testing.md#compare-lan-roles). The comparison lab defaults to one dnsmasq instance per active LAN subnet. In every profile, [WAN DHCP](control-plane.md#wan-leases) runs inside the native network controller.

| `OPENLEPUS_SERVICES` | Wired DHCP | Wired DNS | Simulated radio |
| --- | --- | --- | --- |
| Unset or `combined` | Shared dnsmasq | Shared dnsmasq | One dnsmasq |
| `split` | DHCP-only dnsmasq | DNS-only dnsmasq | Separate dnsmasq workers |
| `dhcp` | MoonBit worker | DNS-only dnsmasq | DHCP worker and DNS-only dnsmasq |
| `dns` | DHCP-only dnsmasq | MoonBit worker | DHCP-only dnsmasq and local MoonBit DNS |
| `native` | MoonBit worker | MoonBit worker | DHCP worker and local DNS worker |

The `combined` profile starts one wired dnsmasq process. Bringing up the simulated radio adds another for its own interface, lease file and local records. In `split`, two processes on each subnet run the same executable with different options. One disables DNS with `--port=0` and owns the lease file. The other has no DHCP range. This separates the cost of a second process from the cost of changing a provider. A test can also stop one role while a client checks that the other still works.

The last three profiles are experiments. The [shared wired image](service-management.md#shared-service-executable-with-real-lan-dhcp) runs four or five roles from one executable. For a matched process comparison the tests append standalone worker archives only to disposable direct-boot routers. The reference and installed test images omit the standalone workers. The six synthetic [launch layout controls](service-management.md#plan-d-experiment) use combined dnsmasq.

## What a role owns

| Resource | Wired | Simulated radio | Lifetime |
| --- | --- | --- | --- |
| Combined worker or DNS-only worker | `/run/dns.pid` | `/run/wlan.pid` | Process lifetime. A DNS-only worker has no lease range or lease writer. |
| Separate DHCP-only worker | `/run/dhcp.pid` | `/run/wlan-dhcp.pid` | Process lifetime. Port zero disables DNS. |
| Leases | `/run/leases` | `/run/wlan.leases` | Single DHCP writer. Preserve the file across worker restarts on the same boot. Read a lease as an allocation, never as proof that a station is connected. |
| WAN resolvers | `/run/wan.servers` in dynamic mode | None | An atomic replacement followed by a reload of the wired DNS owner. An unchanged renewal needs no reload. |
| Network settings | `/state/settings` | `/state/wireless` | Only the controller commits a confirmed change. No provider owns the trial, deadline or rollback. |

The controller translates a subnet's intent into [provider arguments](../apps/network/dns.mbt). The launcher waits for dnsmasq's parent to finish starting the worker. The worker detaches and PID 1 reaps it on exit. The [daemon adapter](../apps/network/daemon.mbt) verifies the program and role-specific PID file argument before sending a signal to a pinned process. A missing PID file with a surviving worker is an ambiguous identity. Do not start a competing instance.

The [portable service contract](../libs/model/service/listener.mbt) identifies each instance by subnet, role and epoch. The [Linux adapter](../apps/network/listeners.mbt) keeps only the latest observation for each role. It captures both epochs before I/O and checks them again before publishing. Replacement invalidates the old instance. Trials stay with the network controller.

At most two launchers run in sequence per subnet. Each has 1.5 s to start and confirm ownership. A failed or cancelled launch waits for cleanup of that batch, bounded by 6 s. A repair targets only missing workers and leaves a healthy peer running. The two stop operations can proceed concurrently.

The local TXT transaction tests DNS on the specified interface. In the split profile, a live DHCP process is an ownership check only. Verify a usable lease and the returned options from a separate client on that subnet. Keep upstream reachability, station association, DNS readiness and address assignment as separate observations.

## MoonBit LAN DHCP

The [lease engine](../libs/model/service/dhcp/) accepts a scope, a bounded store, an explicit pool and monotonic seconds. Use one store per logical IPv4 network. Ethernet and Wi-Fi on the same bridge share a pool, options and reservations. Within this pool, a valid client identifier takes precedence over the hardware address. A MAC reservation still requires the specified hardware address. A replacement fences the previous handle before it can commit another grant. Only active leases and quarantines survive a change of generation. A disconnected client can still hold a lease. Pool counts distinguish offers, bindings, quarantines and available slots. The last 32 changes accompany the snapshot. Take a new snapshot when the generation changes or the revision sequence has a gap.

The [Linux worker](../apps/daemons/dhcpd/) runs in the foreground once per active subnet. The controller supplies the device, range and reservations. The worker signals ownership after acquiring the exclusive LAN lock, interface-bound UDP port 67 and a send-only Ethernet transport. The controller checks the child's PID. DNS and management can start while the worker verifies its lease archive. A DHCP-only repair leaves the DNS worker running.

One UDP reader and a bounded set of [address observers](#checking-a-new-address) hand events to a single writer without a buffered queue. The writer serializes each transition, checkpoint and optional nonblocking reply. A lost datagram can be retried. An oversized or malformed request receives no answer. MoonBit owns the lock, readiness notification and [IPv4 and UDP framing](../libs/model/service/dhcp/datagram.mbt), including the IPv4 header checksum.

The async UDP listener binds before exposing its descriptor. The [MoonBit Linux adapter](../apps/daemons/dhcpd/link.mbt) uses libc FFI to [restrict ingress to the LAN](https://man7.org/linux/man-pages/man7/socket.7.html) and discard datagrams queued during binding. Its send-only [packet socket](https://man7.org/linux/man-pages/man7/packet.7.html) can deliver unicast directly to the client MAC before the client can answer ARP. This prototype needs privileged Linux socket access. It leaves the neighbour table unchanged.

The worker owns the UDP and Ethernet descriptors. Each observer closes its temporary socket on completion or cancellation. Each FFI call borrows its buffers until it returns. The adapter targets Linux x86-64 and little-endian ARM64. The [Ethernet adapter](../services/linux/ethernet/link.mbt) also delivers initial WAN DHCP broadcasts. Its [layout test](../services/linux/ethernet/link_wbtest.mbt) checks the 20-byte `sockaddr_ll` against a fixed vector, including native byte order for the interface index and network byte order for the EtherType. Check the target headers for socket flags, type widths and field offsets before adding another ABI.

### Lease recovery and reservations

Both `dhcp` and `native` use the wired MoonBit DHCP worker for lease recovery, storage status and pool counts. The `dns` profile keeps dnsmasq for DHCP and honors previously confirmed reservations.

The main LAN store holds at most 4,096 rows including addresses outside the current range. Offers last 60 seconds. Requested leases range from eight seconds to one hour. A matching DECLINE blocks the address for 600 seconds. These limits and the following recovery rules are OpenLepus policy.

| Owner and file | Contents and recovery |
| --- | --- |
| Network controller · `/state/settings` | The confirmed pool and up to 32 distinct MAC and IPv4 pairs. A surviving `.prev` takes priority over an interrupted replacement. |
| DHCP worker · `/state/dhcp-lan.v1` | [Versioned snapshot](../apps/daemons/internal/dhcp_worker/archive.mbt) of bindings, original client identifiers and hostnames, quarantines and old-address holds. The worker syncs the staged file, renames it over the primary and syncs the directory before acknowledging a changed grant. Offers stay in memory. |
| DHCP worker · `/state/dhcp-lan.v1.initialized` | Records successful initialization before the first grant. A missing primary on an initialized disk suspends allocation. An interrupted `.tmp` never supersedes the primary. |
| DHCP worker · `/run/leases` and `/run/dhcp.storage` | One atomic report contains the pool counts, visible leases, holds and boot deadlines. The separate storage record distinguishes loading, ready, read-only, invalid and failed. A worker reconstructs both from durable state. Its lock, PID and sockets last only for its lifetime. |

A separate simulated radio uses [its own authority](../apps/daemons/dhcpd/radio.mbt) for the 61 addresses from `10.43.0.20` through `10.43.0.80`. Its lock, PID, `/run/wlan.leases`, `/run/wlan-dhcp.storage`, `/state/dhcp-radio.v1` and initialization marker belong to that subnet. Distinct archive headers prevent accidental reuse across networks. The radio receives no LAN reservations. In the [bridged lab](../tests/e2e/host/lan/lan_scope_test.mbt), only the main LAN authority runs. Stopping the access point leaves that bridge and its wired port up.

The [volume adapter](../apps/daemons/dhcpd/volume.mbt) pins the mounted ext4 directory. At maximum size, two archives occupy less than 14 MiB on the 24 MiB test disk. CRC-32 detects accidental damage. A complete disk rollback or loss of both files cannot be distinguished reliably from earlier or fresh media. The worker cannot establish continuity across that boundary.

The Linux worker [prepares a reply](../libs/model/service/dhcp/delivery.mbt) once and checks it again after storage and packet encoding. A new offer advertises the proposed duration while the offer is valid. A committed lease has a fixed deadline. If encoding crosses a second boundary and the remaining lifetime changes, the [sender](../apps/daemons/internal/dhcp_worker/delivery.mbt) rebuilds the packet once. It never repeats allocation, the checkpoint or a send attempt. Expiry, a reversed clock, cancellation, a change of ownership or a second change in the advertised lifetime suppresses the reply.

The [cold-start test](../tests/e2e/host/lan/dhcp_delivery_test.mbt) compares client observations with opt-in counters for reception, storage availability, suppression and transmission. It records no addresses or client identifiers. [Web Rescue](../platform/efi/rescue/network.c) processes the request synchronously with a volatile store. It has no asynchronous checkpoint or same-second send condition. Firmware buffer availability and link delivery remain separate limits.

During recovery the worker checks every record before serving. On the same boot it keeps absolute boot-clock deadlines. The lab lacks a trusted clock across boots, so it subtracts only the time measured in the new boot from the last saved remaining lifetime. That can reserve an address longer than needed. A read-only store can report known bindings through expiry. Unverified state, a failed commit or a read-only volume suspends grants. Existing DNS and local management remain independent. A missing settings disk at initial boot still follows the [board startup policy](architecture.md).

An address remains occupied through its final boot-clock second. Rounding down a request timestamp must never let another client take over early. A delayed shorter renewal cannot reduce an existing commitment. If a client moves to another pool, it might miss the ACK for its new address. Keep the old address unavailable until its original deadline, even across worker replacement and rollback. This hold consumes a table slot without adding a second visible lease or reporting a conflict.

In the wired editor, reserve addresses within the pool. Each reservation requires a unicast MAC. The browser and device check duplicates and live leases. A trial pool must exclude the proposed and rollback management addresses. The controller rechecks leases, holds and quarantines after stopping the old worker. Only confirmation saves the trial. A client identifier still distinguishes different leases from one MAC.

A rollback can restore a reservation whose address was leased to someone else during the trial. Hold that binding through its original deadline and limit renewal to the remaining time. Release or expiry makes the address eligible for its reserved owner. The pool report excludes idle reservations from dynamic availability. A lease by itself says nothing about the client's current connection.

Use a separate link and fresh disposable media for independent comparisons. In the [earlier cold-boot experiment](provider-review.md#wired-recovery-across-cold-boots), dnsmasq received confirmed reservations as [static entries](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html). Neither provider imported the other's dynamic leases. Creating or changing a reservation in the editor requires the OpenLepus DHCP worker.

The firmware recovery pool starts empty, rejects imported bindings and leaves Linux settings untouched. The standard Web Rescue image still uses its fixed address.

### Checking a new address

On a directly attached LAN, the optional [Linux worker](../apps/daemons/internal/dhcp_worker/worker.mbt) and [recovery server](../apps/rescue/server/dhcp.mbt) share the same [allocation check](../libs/model/service/dhcp/conflict.mbt). A new candidate occupies one pool slot before the server sends one ARP request. It cannot be selected or simultaneously offered to another client. The 60-second offer starts only after the check. A valid binding, renewal or retry of a current offer can proceed without another wait.

| Observation | Result |
| --- | --- |
| Matching reply for the candidate, addressed to this server with consistent link and ARP identities | Quarantine the address for 600 seconds as for a valid DECLINE. Try another eligible address, up to four candidates per DISCOVER. A reserved client cannot switch to another address. |
| Successful send and no matching reply through the 100 ms observation window | Offer the candidate if the engine, check token and allocation are still current. |
| Failed I/O, exhausted observation budget or no capacity | Withdraw the pending check and make no offer. The client can retry. An expired or retired check cannot authorize a new allocation. |

The nominal observation budget is at most 400 ms per DISCOVER, plus scheduling, storage and delivery. Each checking slot expires at its starting whole second plus two, independently of the observation deadline. Checking temporarily reduces availability without increasing the offer count. The existing `declined` count includes both kinds of quarantined address. The engine drops checks on stop or pool replacement. An observed conflict survives a Linux restart through the existing quarantine record. The recovery server has no durable lease store.

- **Linux** runs up to four [observers](../apps/daemons/dhcpd/conflict.mbt), each with one temporary ARP socket bound to the LAN. They read at 5 ms and again after 95 ms, with a total limit of 32 frames each. The single writer checkpoints a conflict before starting an alternative. A full set of observers defers new allocations to client retries while the writer can still handle renewals. UDP buffering and disk sync can still delay delivery.
- **Web Rescue** tracks up to four checks in the existing [firmware pump](../platform/efi/rescue/network.c). Timing starts after transmit completes. The pump inspects a reply before passing the same frame to lwIP. An empty receive queue and no known link loss are required to count silence. A busy queue at the deadline abandons the check. The fixed-address browser path remains available if the pool is full.

Silence is weak evidence. A sleeping host, loss or a delayed reply can hide a conflict. ARP has no transaction ID and a stale reply can also exclude a free address. Retain [client checks and DECLINE](protocols.md#directly-attached-dhcpv4-clients). See the [isolated measurements](provider-review.md#address-check-follow-up) for the latency cost.

### DHCP in firmware

The [recovery adapter](../apps/rescue/server/dhcp.mbt) owns one volatile store and a 64-bit timer in counter seconds. It borrows one input and one output buffer from the firmware pump. The [Ethernet decoder](../libs/model/service/dhcp/ethernet.mbt) accepts directly attached IPv4 clients on UDP 68 to 67, including clients still using the unspecified address. Check the IPv4 checksum, lengths, fragmentation, Ethernet addresses and any supplied UDP checksum before changing the pool. Both targets share [outbound framing](../libs/model/service/dhcp/datagram.mbt). A client can receive a unicast OFFER before answering ARP.

The [test profile](testing.md#dhcp-in-web-rescue) requires the designated recovery NIC. Losing a client or link does not release an address. Time continues to advance while the link is idle. Stopping the image discards all bindings. Use a separate recovery link and renew on the Linux LAN after a restart. Never run the two servers on overlapping pools. Without the previous binding and its deadline, a new owner could offer the same address to another client even if both owners used identical settings.

## MoonBit DNS

Each [Linux DNS worker](../apps/daemons/dnsd/) binds UDP and TCP port 53 on its subnet address. The wired worker reads a static upstream or the current WAN lease. It advertises recursion and returns SERVFAIL for recursive external queries while waiting for a lease. The separate simulated radio answers locally, clears the recursion available bit and returns REFUSED for external names. Both answer the local readiness query. Only the lab adds `origin.test`. A successful local lookup says nothing about the upstream.

The [controller](../apps/network/provider.mbt) waits for both listeners and a matching worker PID. A change to the WAN resolver replaces the server file atomically. The controller requests a reload over that child's pipe and waits for its acknowledgement. The [forwarder](../libs/model/service/dns/forward.mbt) advances its generation on replacement, invalidates cached answers and rejects late responses. A restart reads the latest snapshot into an empty cache. No DNS worker writes leases.

The wired worker also follows the [current lease table](../services/router/lease_names.mbt) from either DHCP provider. It checks the role, process start time, active pool and file revisions. A change invalidates the previous snapshot. A one-second poll checks ownership and file metadata even if a notification is lost. A full read follows within five seconds. Unverified or expired bindings grant no name. This rule also applies when the dashboard can still display an older table. Client lookups use an in-memory index of at most 4,096 bindings.

The [lab naming policy](protocols.md#dns-forwarding-and-local-answers) is confined to the main LAN. A bridged station participates like a wired peer. A separate radio neither publishes names here nor imports these leases. Configured owners take precedence. Dynamic answers have TTL zero and bypass both caches. If a lease changes while a local answer waits for the writer, the worker looks up the name again before sending.

Per worker, up to 48 UDP tasks and 16 TCP connections share 32 upstream slots. TCP accepts up to 32 length-prefixed requests per connection in order, with three seconds per read and one second per write. The [resolver selection](control-plane.md#wan-leases) permits up to two servers in lease order. Each receives at most one attempt per transport with a one-second deadline per attempt. A truncated UDP answer permits one TCP retry on that server. Local answers and cache hits need no upstream slot. The UDP response ceiling is 1,232 bytes.

Keep 32 slots so slow misses alone cannot occupy all 48 UDP tasks. Once every slot is in use, the worker immediately returns SERVFAIL for another recursive miss. It does not queue the request, cache the rejection or refresh the last upstream result. The worker counts these replies in `capacity_rejections` across resolver changes until restart. Missing resolvers, upstream SERVFAIL and timeouts do not increment this count. The dashboard shows an unreported count separately from zero and hides it for local-only listeners.

The [dashboard](../apps/dashboard/dns.mbt) shows separate wired and wireless checks. Worker counters cover valid questions, local and cache hits, successful forwarding, failure categories and alternate attempts and successes. A failed primary and successful alternate contribute to both outcomes. The fixed readiness query is excluded. Totals survive reload and reset on worker replacement. Reports contain no question names or client addresses. The controller probe and worker report must agree on process identity and resolver generation. Both expire after six seconds. A cache hit or a local answer cannot extend the last upstream result.

The [report writers](../services/router/dns.mbt) stage and replace `lan.stats`, `lan.check`, `radio.stats` and `radio.check` inside `/run/dns/`. The lease watcher ignores this directory. Keeping temporary files here too avoids a scan of `/run` on each publication. PID files and leases stay in their original locations. If the directory disappears, the writers recreate it on demand. Health requires a fresh pair of reports again.

The in-memory [cache](../libs/model/service/dns/cache.mbt) holds up to 128 responses of at most 4,096 bytes each. Age positive records by their remaining TTL. For negative results use the applicable SOA lifetime and distinguish a missing name from a missing type. Temporary failures use a separate backoff. See the [protocol cases](protocols.md#dns-forwarding-and-local-answers) for exclusions and the [loopback fixture](../tests/e2e/host/lan/dns_forwarder_test.mbt) for controlled upstream behavior.

## Linux provider interfaces

The [pinned Alpine packages](../platform/linux/lab.sha256) supply AArch64 musl programs. The [network](../platform/linux/network.list) and [radio](../platform/linux/radio.list) manifests select which of their files reach a guest. The controller is statically linked. Loading a shared library requires a different build or a separate worker. License identifiers below come from package metadata.

| Operation | Available interface | Boundary and cleanup |
| --- | --- | --- |
| Assign a LAN lease or answer DNS | dnsmasq 2.91, GPL-2.0-or-later. The [documented options](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html) include DHCP-only operation with `--port=0`, per-interface binding and a DHCP lease file. The package has no embedding library or headers. | Keep arguments private to the adapter. Track the worker by subnet, role and instance. Only the DHCP owner writes leases. Only the wired DNS owner reads the WAN server file on reload. |
| Obtain a WAN lease | The [native DHCP client](../libs/model/service/dhcp/client_state.mbt) exchanges packets through a [link-bound Linux adapter](../services/linux/dhcpclient/transport.mbt). | Close the session on replacement. The controller validates and owns the address, gateway and resolver. |
| Configure an access point, observe readiness and associations | hostapd and wpa_supplicant 2.11, BSD-3-Clause. The [control interface](https://w1.fi/wpa_supplicant/devel/ctrl_iface_page.html) supports requests and separate subscriptions. Neither package ships a linkable wpa_ctrl library. | Keep the AP process and its private configuration. [Current queries](../apps/network/radio.mbt) use hostapd_cli. A datagram adapter needs separate request and event sockets, bounded reply copies and detach on close. The simulated station and its network namespace are lab fixtures. |
| Apply and observe links, addresses and routes | BusyBox ip and the lab's iproute2 6.17.0 (GPL-2.0-or-later). Linux provides rtnetlink. [libnl-route](https://www.infradead.org/~tgr/libnl/doc/route.html) 3.11.0, LGPL-2.1-or-later, is in the package and omitted from the router manifests. | Keep the current adapter. A netlink client needs to correlate requests and acknowledgements, repeat interrupted dumps, release referenced objects and copy event data before a callback returns. |
| Install and read back forwarding policy | [libnftables](https://wiki.nftables.org/wiki-nftables/index.php/Portal%3ADeveloperDocs/nftables_internals) 1.1.5 and libnftnl 1.3.0, GPL-2.0-or-later, and libmnl 1.0.5, LGPL-2.1-or-later. The router includes versioned shared libraries but no development headers. | Keep [nft](../apps/network/forwarding.mbt) isolated. Replace only `table ip router` and verify its contents. An embedded caller must copy diagnostic and result buffers while the context is valid, handle errors and free the context. |

An isolated ARM64 Linux link check used the staged musl loader and versioned libraries plus libnl-route from the pinned package. It opened and closed a libmnl socket and allocated and released an nftables context, an nftnl table and a libnl route. The probe declared only those external functions, had no network device and changed no policy. This checks symbol availability and object lifetime. It leaves real operations, cancellation, failure isolation, development headers and redistribution review open for any future binding.

A [separate ARM64 trial](https://github.com/openlepus/openlepus/issues/87) reported that adding a library dependency to the whole network executable could also prevent the WAN callback from starting when that library was absent. It also found that an address could survive a rejected route change. Keep short reads independent of the policy writer, re-observe partial results and test restoration before replacing the current adapters. The [protocol matrix](protocols.md) covers transport and codec suitability for the two LAN roles.

## Provider review criteria

The [matched review](provider-review.md) records DHCP and DNS behavior, pre-boot firmware results and the remaining hardware checks. Protocol requirements come from the [reference cases](protocols.md). Matching dnsmasq behavior is not a release criterion.

Use the [wired comparison](../tests/service-bench/README.md) for the headless workload. It records hashes of the kernel, root, executables and observer, checks the provider processes at runtime, then measures delivery, readback, confirmation and timeout recovery. Keep the unmodified executable as a control for the loop counter. Compare client transactions separately on the socket-only LAN.

Compare the same root, workload, one Cortex-A57 vCPU and 256 MiB per router under TCG. Keep wired and simulated radio profiles separate. Use combined dnsmasq as the development baseline and split dnsmasq to isolate process overhead. Compare one replacement at a time with split dnsmasq, then both together. Keep controller polling, browser demand and upstream delays fixed.

The following are engineering limits for this comparison. They do not qualify a board.

- Any duplicate address, conflicting listener, late publication from a retired instance, lost confirmed setting, failed rollback, mandatory protocol failure or unavailable management path fails the review.
- Keep the 500 ms local DNS deadline, 2 s routine health budget, 8 s wired apply budget and 25 s radio apply budget. A failed worker must recover by the next successful repair under the same retry policy. Report the interval of lost service separately.
- Use at least three fresh boots per combination and 20 successful samples per latency class for a percentile. Report failures and counts separately. For lease acquisition, DNS hits, DNS misses and request observation, allow a p95 increase of at most the larger of 20% or 10 ms over the matched reference. Treat smaller samples as exploratory.
- Keep idle and peak router memory within 4 MiB of the matched reference per replaced role, compressed root growth within 1 MiB per role, and controller wakeups within 10% over matched one-minute idle windows. Record worker wakeups and overload separately. No unbounded queue or growing retained state after cleanup is acceptable.
- Firmware has separate budgets and requires a separate enablement decision.
