# Device control plane

On an OpenLepus router the Web dashboard is the operator's entry point. The device owns the configuration and runs the control loops. A closed browser, a disconnected subscription or a restarted manager cannot extend a trial or cancel a rollback. The serial console in the simulator is a lab instrument.

## Ownership

The network controller owns desired state and deadlines even when the [Linux supervisor](service-management.md#ownership-and-retirement) owns worker lifetimes. In Plan D each LAN worker receives a new instance only after the old one exits. Restarting the manager leaves the controller session and worker generations intact.

| Boundary | Reads | Owns |
| --- | --- | --- |
| [Dashboard](../apps/dashboard/) | Public snapshots, capabilities and localized responses | Unsaved input, selection, connection state and bounded chart history |
| [HTTP adapter](../apps/manager/internal/dashboard/) | Authorized requests, origin, address, content type and body | Transport checks, decoding, status codes and localized replies |
| [Router service](../services/router/) | Current board, active settings, leases and pending work | Admission, the manager's write gate, typed inboxes and public snapshot format |
| [Network owner](../apps/network/) | Requests, confirmed records and Linux observations | Wired and radio trials, rollback, daemon configuration and repairs |
| [Firmware service](../services/firmware/) | Running slot, authenticated image and disk readback | Selection of the inactive slot and publication of the boot record |
| [Init](../apps/init/) | Boot mode, monotonic time, confirmation and restart records | Independent manager and network supervision, system trial expiry and reboot |

The [public model](../libs/model/) has no HTTP or rendering dependency. The [UI model](../libs/model/ui/) depends on the public model. Linux adapters supply observations and corrective operations to [a generic reconciler](../services/control/reconcile.mbt). A new service can report health through the existing scheduler and subscription protocol. When extending a closed set such as [service identities](../libs/model/health.mbt), update the exhaustive matches. Publish the typed identity and [localize its display name](i18n.md#editing-the-catalogue) in the UI for every supported locale. New operator commands need an explicit [typed action](../libs/model/admin.mbt) and admission rules.

The manager serializes operations that share the device. This gate is local to one manager process. Each controller reads its own private request file and publishes the result before removing the request. Only the network process writes confirmed network settings. The manager never reads the saved network passphrase to confirm a change.

### Decisions and effects

A runtime drives I/O, time and cancellation. A trial holds a candidate,
its last durable value and its deadline. A controller reconciles that
intent against observations. A supervisor owns process replacement and
reaping. The feed publishes observations to bounded readers. A new reader
or a reconnect never starts work in any of these owners.

[RestartGate](../libs/model/service/restart.mbt) is a single in-memory
slot per supervisor. The owner serializes admission and completion without
yielding inside either transition. Only the adapter authenticates peers,
selects the target, reads its epoch and decides availability.

| State and event | Outcome and next state |
| --- | --- |
| Any request with invalid syntax or an old owner | Reject without changing the slot |
| Empty or a different operation after completion | Admit a current, available target and enter Running before starting its effect |
| Running | Return Pending for the same request, Conflict for different fields under its ID or Busy for another ID |
| Matching completion, including cancellation reported as failure | Store Done once. Ignore unmatched and late completions |
| Retry of the retained ID | Return the stored result for the exact request or Conflict for different fields |
| Supervisor replacement | Create an empty slot with a fresh owner. Old requests cannot finish work here |

The next admission evicts the previous result. Callers must not reuse an
operation ID for different work. PID 1 and the network owner share this
rule. Their process checks and effect lifetimes remain independent. Trial
seconds, DNS milliseconds and supervisor epochs have different meanings.
Keep timeout, capacity and retry policy with each protocol.

## Intent, trials and observations

An operator can edit a draft without changing the device. A successful apply request queues a candidate. The network owner activates it, then sets a deadline in seconds since boot. The [trial model](../libs/model/service/trial.mbt) stores the candidate and the last confirmed value together. Observations of a failed service never replace either value.

| Event | Owner action | Result visible to the operator |
| --- | --- | --- |
| A candidate fails validation | Reject before activation | Existing settings remain active |
| Activation fails | Reapply the saved value, retrying failed restoration | The previous configuration returns after successful restoration |
| Activation succeeds | Keep the saved value and publish the candidate with a deadline | The operator can reconnect and confirm |
| Confirmation arrives before expiry | Match the current trial and check radio readiness for a radio change. Save the candidate | A zero deadline reports completion after the save succeeds |
| Saving fails before file replacement | Retain the pending trial and its original deadline | The operator can confirm again while time remains |
| A timely confirmation replaced the file but a directory flush failed | Retry the remaining durability steps | The save is unresolved until both directory changes are durable |
| An unconfirmed trial reaches its deadline, including equality | Restore the saved value even if a confirmation just arrived | The unconfirmed candidate is discarded |

Wired and wireless changes have independent [30-second windows](../libs/model/settings.mbt). The isolated quick test shortens these windows explicitly. Each activation publishes a fresh `trial_id` with its deadline. The dashboard sends both fields in a JSON object. The manager and the owner each check the pair. A deadline alone cannot confirm a trial, even when it matches the current clock. The device rechecks expiry after the radio probe. An HTTP 202 acknowledges admission, and the next snapshot reports the result.

### Wired IPv4 changes

On an unconfigured device the [network owner](../apps/network/board.mbt) advertises the original LAN address in the optional `setup_lan` field. The [setup prompt](../apps/dashboard/setup.mbt) opens the wired editor and follows its existing trial, including the confirmation ID and device deadline. No browser flag or new credential is part of the feed.

The first confirmed save can use the original defaults. A temporary `settings.setup` marker distinguishes a backup of those defaults from an intentional save if the first write is interrupted. The owner removes the marker on completion and a factory reset clears it. Recovery mode suppresses setup.

A confirmed wired record counts as configured, even if it holds the defaults. Unless the first wired save was interrupted, saving wireless settings first and rebooting also skips the prompt. The wired editor remains available.

The board assigns the WAN and LAN ports. The [settings model](../libs/model/settings.mbt) pairs each IPv4 address with a prefix length. The browser and the service check the candidate against the connected subnets and DHCP leases. The gateway must be another usable address on the WAN. The LAN pool must fit its subnet and exclude the management address. A board that reserves a wireless subnet keeps it reserved while the AP is disabled.

The [wired controller](../apps/network/wired.mbt) applies the WAN mode, LAN address, forwarding policy, DHCP range, DNS settings and HTTPS listener as one trial. The LAN advertises the router as gateway and DNS server. Reconnect at the proposed management address to confirm. Failure or expiry restores the previous plan, including the old management listener.

The dashboard, controller and storage use the same complete wired plan. It includes `wan_mode`, both addresses and prefix lengths, gateway, resolver, both pool bounds and `allow_http`. Only `reservations` is optional. Missing or unknown fields invalidate the plan.

### LAN lease observations

The Linux worker owns lease decisions even with no browser connected. In the [board design](architecture.md), the OpenLepus DHCP server starts with an empty lease table on first installation and restores its own durable leases after a restart. It does not import leases from another server or switch back to dnsmasq.

The manager's [lease source](../services/router/lease_source.mbt) watches the public table and the identity of its writer. On the [standalone wired device](testing.md#standalone-wired-image), the OpenLepus DHCP worker has its own identity and also publishes storage health. In the [combined reference profile](service-providers.md), dnsmasq publishes under the DNS worker identity.

The manager assigns each observed owner a local generation for [dashboard delivery](reactivity.md). A disconnected client may still have a valid lease. A retained table alone cannot establish worker health. The controller continues checking services and enforcing trial deadlines independently. The write gate checks current lease data separately from the display cache.

### WAN leases

Select **Obtain WAN settings via DHCP** to try automatic configuration. You can confirm over the LAN while the router is still waiting for a lease. The router saves the mode and retains the last static settings for switching back. It acquires a fresh lease on boot.

The [Linux transport](../services/linux/dhcpclient/transport.mbt) broadcasts DHCPDISCOVER and the initial DHCPREQUEST from `0.0.0.0:68` to `255.255.255.255:67`. It supplies the IPv4 header so Linux cannot select the LAN address on an unnumbered WAN. Renewal and rebinding use the existing WAN lease through UDP.

The [client](../libs/model/service/dhcp/client_state.mbt) gives discovery and selection a shared 60-second budget. The first retry waits two seconds. Each subsequent send doubles the wait. Accepting an offer sends a request immediately without extending the budget. At the deadline the client ignores late replies and starts discovery with a new transaction ID, so a silent server cannot keep another server from taking over.

Acquisition, retries and lease timers use milliseconds since boot, including suspend. Resetting the transport preserves the installed lease's exact deadline. The public snapshot rounds a fractional expiry up to the next whole boot second. Changing the wall clock cannot extend or shorten the lease. An invalid WAN hardware address leaves the LAN running while the controller retries with a delay capped at one minute.

The [WAN adapter](../apps/network/wan_client.mbt) runs a native DHCP client in the controller for discovery and renewal. The owner validates the resulting IPv4 address, subnet mask, first gateway, first resolver and lease time together. It rejects a subnet that overlaps the LAN or a reserved radio network. An unchanged renewal extends the deadline. A DHCPNAK or expiry withdraws the address, default route and upstream DNS. A missed gateway ping alone cannot revoke a lease.

The dashboard shows the primary resolver. The [dnsmasq reference](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html) uses that address alone. With the [OpenLepus DNS forwarder](service-providers.md#moonbit-dns), the owner can also use the second address from the same DHCP acknowledgement. It must differ from the first and pass the same address and subnet checks. A change to either selected address reloads the worker and clears its cache. Renewal with the same selection keeps the cache. Static settings have one resolver. The local DHCP server and HTTPS listener keep running during acquisition, renewal and expiry.

The protocol references are [RFC 2131 §4.4](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.4) for acquisition, [§4.4.5](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.4.5) for renewal and rebinding, [RFC 2132 §9](https://www.rfc-editor.org/rfc/rfc2132.html#section-9) for lease options and [RFC 6842 §3](https://www.rfc-editor.org/rfc/rfc6842.html#section-3) for echoed client identifiers. The client checks an echoed identifier when present, follows valid server-selected T1/T2 timers and falls back to the standard defaults when absent. Classless static routes (option 121) are outside this profile.

### Controller interruption

Init [supervises](../apps/init/supervisor.mbt) the manager and network owner separately. It waits for the exact child to exit before starting a replacement. Repeated early exits back off from two to eight seconds. A suspended owner keeps its PID and its trial deadline. The manager disables writes when progress expires. Restarting only the manager leaves network services and trials running.

After an exit, the new owner discards outstanding requests, claims a new [inbox generation](../services/router/requests.mbt) and starts from confirmed settings. A request still in flight to the previous generation cannot activate on the replacement. The owner reuses matching mounts, reconciles the listeners and interfaces, and publishes a new checkpoint. An unconfirmed trial ends without a new deadline. Network reconfiguration can briefly interrupt forwarding.

The lab radio task can restart independently. It reuses the station namespace, reports unknown state on failure and retries with backoff. Wired management remains available while the radio is unavailable.

### Interrupted saves

Each [settings record](../apps/network/store.mbt) has its own recovery file. The owner writes and synchronizes the last confirmed settings, including defaults on the first save, as `.prev` before replacing the active file. It synchronizes the replacement and its directory, removes `.prev`, then synchronizes the directory again before reporting success. On restart, a surviving `.prev` takes precedence over a readable replacement. Factory reset removes both records and temporary files.

The [owner](../apps/network/persistence.mbt) reports wired and wireless storage separately in `network.status`. A failed write permits another confirmation of that trial. An unresolved replacement or a failed restoration blocks conflicting writes. The manager continues to serve observations. Retries start at 500 ms and double up to 30 seconds. Once the confirmed network is running again, a disk retry leaves the listeners alone. A reboot during an unresolved save can discard the candidate even after the browser received HTTP 202.

The [system trial](../apps/init/main.mbt) has a separate 90-second limit. Only A and B are [writable system slots](../libs/model/boot.mbt). Recovery can be the running image. Verification and durable readback precede the one-shot boot request. The bootloader retains the confirmed slot until a running trial is confirmed.

## What a controller can repair

The [network checks](../apps/network/health.mbt) run under the same owner as activation and rollback. A pending trial suspends background repairs for its own group and clears that group's health entries. A confirmed value resumes observation. Each check has one in-flight operation and holds no queue of old configurations.

| Resource | Evidence used for readiness | Correction on known drift |
| --- | --- | --- |
| Wired or radio DNS | The same DNS owner before and after a correct local DNS reply | Start the missing DNS worker only after confirmed absence and local port refusal |
| DHCP on the same subnet | Identity of the shared worker or a separately identified DHCP process | Restore a missing separate lease worker independently. Use the DNS check to decide replacement of a shared worker. |
| Management proxy | `/run/https.pid` matches the manager executable with the `httpd` role and a LAN address | Start the [HTTPS worker](service-management.md#https-worker) on the active LAN address |
| IPv4 forwarding | The kernel forwarding switch is enabled and the owned nftables table exists | Replace only the owned table and enable forwarding |
| Access point | A matching hostapd reports enabled, or the desired disabled AP is absent | Reapply the confirmed radio configuration |

The [local DNS check](../apps/network/dns_probe.mbt) sends one nonrecursive TXT query for `ready.openlepus.test` to port 53 on the active LAN address or the enabled radio's gateway. Each [DNS listener](../apps/network/dns.mbt) answers locally with `wired` or `wireless`. The owner checks the address, transaction ID, question and answer.

The dashboard retains one health entry per subnet across both [provider layouts](service-providers.md). A ready entry confirms a local DNS answer and process ownership. Verify address assignment with a separate [client transaction](testing.md#service-targets). A successful DNS query cannot prove that the pool has free addresses or a lease request will succeed.

An intentionally disabled AP suspends checks and repairs for its subnet. On reactivation, the owner verifies the local listener before the station requests a lease. Starting a missing service during this operation is part of activation and leaves the periodic repair counter unchanged.

Silence for 500 ms yields `TimedOut`. A malformed answer or ambiguous [process identity](../apps/network/daemon.mbt) yields `Unknown`. Neither authorizes a restart. Only `Drifted` permits a targeted repair. The owner probes again after the repair and increments the public recovery count only if the second observation is `Ready`. The [forwarding adapter](../apps/network/forwarding.mbt) uses the [nft table commands](https://netfilter.org/projects/nftables/manpage.html) to keep other tables intact.

The default interval and check timeout are two seconds. The forwarding interval is ten seconds because the probe starts a process. AP work has a 25-second timeout to allow station association and DHCP. Failed checks back off to a maximum of 30 seconds. Due wired checks run concurrently and publish in a stable order after all three finish. Wireless checks run in sequence because a station reconnect needs DHCP. Each group waits for its active checks before changing settings or starting a new round.

Each `health` entry in `network.status` records the check completion time in whole seconds since boot as `at`. Cached results keep their timestamp. The dashboard flags results aged six seconds or more as stale, with a 24-second threshold for forwarding. A missing or future timestamp leaves the result unknown. Controller progress expires separately.

The DNS response proves that the local listener answered that question. DHCP lease acquisition, upstream name resolution and internet reachability require separate evidence. The HTTPS worker's process identity cannot establish TLS reachability. AP state cannot establish client association. Table presence cannot establish rule-by-rule equality. Loss of the upstream never authorizes a local service restart. A permanently unreadable device requires separate recovery.

## What the dashboard can verify

| Evidence | What it establishes | What remains unknown |
| --- | --- | --- |
| Feed heartbeat or a fresh host sample | The manager can deliver a message to this browser. | Whether the network owner is still processing requests. |
| Public records under `/run` | The last state the network owner published. Unchanged values normally cause no write. | Whether the owner still has control. An old record can also belong to a healthy idle service. |
| [Controller progress](../services/router/progress.mbt) | The same live network process recently advanced its main control loop. | Whether an individual service is ready or a pending command succeeded. |
| [WAN mode and lease](../libs/model/uplink.mbt) | The active address, default gateway and resolver, or the absence of a valid lease. | Whether the upstream is reachable. |
| [Gateway probe](../apps/network/main.mbt) | Whether the router received a reply from the active next hop. | Whether an upstream resolver or an internet destination responds. |
| [DNS observations](../services/router/dns.mbt) | The latest local check and, independently, the last completed upstream exchange on the current resolver set. | Whether a cached or local answer could also be obtained from an upstream now. |
| [Service checks](../apps/network/health.mbt) | The result of each specific local check. | Whether clients can complete an end-to-end transaction. |
| [Wired DHCP leases](../services/router/snapshot.mbt) | The address server recorded these bindings, with expiry times on the device wall clock. | Whether a device is still connected. |
| [MoonBit DHCP pool](service-providers.md#lease-recovery-and-reservations) | The current range's offers, bindings, declined and held addresses, free dynamic slots and lease storage state. | Whether a given client can renew. A reserved client can obtain its own address even when no dynamic slots remain. |
| [Radio inventory](../apps/network/board.mbt) | A successful empty inventory establishes absence. An incomplete simulated pair leaves the observation unknown. | Whether a configured access point is ready. |
| [Access point](../apps/network/observations.mbt) | Whether the AP is ready and, if queried successfully, which stations are associated and authorized. | Whether an associated station has an address or can reach a service. |

The [network observations](reactivity.md#network-observations) expire independently of controller progress. A missing reply can coexist with a healthy controller. A disabled radio requires an intentional shutdown and an absent AP process. An enabled radio with a stopped AP is unready. A failed read leaves its result unknown. None of these display readings authorizes a repair.

The [main loop](../apps/network/router.mbt) records progress at startup and on both sides of the wired checks, even when settings stay unchanged and no browser is connected. It replaces the private `/run/observations/network-progress` file at most once per whole second of device uptime. The record binds the PID to the process start time from Linux `/proc`. A reaped process, a zombie or a reused PID loses authority on the next check. Missing, malformed or future-dated evidence leaves control unverified.

The controller stages and replaces `network-progress`, `wired-health` and `link` together with their temporary files under `/run/observations/`. The manager and DNS watchers ignore this directory. Timestamp renewals can then proceed without rescanning the lease directory. A changed public observation still signals `/run/observation-changed`. Each producer recreates a missing directory on its next write. Readers require fresh records there and ignore any older copies at the root of `/run`.

The record expires when its age reaches **10 whole seconds** on the device clock. A wired activation has an eight-second budget plus a 400 ms response drain. Two checkpoints bracket the wired checks. Their two-second budgets overlap. Scheduling and cancellation can add time. Radio work can take 25 seconds in a separate task. Neither that task nor the gateway probe can renew the main loop's evidence. A blocked rollback can therefore leave the dashboard read-only until the loop progresses again.

The [write gate](../services/router/gate.mbt) checks the owner on the device for network changes and confirmations, system updates, system confirmation, restart and factory reset. An unavailable owner yields HTTP 503 with code `controller_unavailable` before the request is queued. An upload also requires fresh evidence before selecting the next boot slot. A trial keeps its original deadline. At expiry the browser waits for the owner's result and the device refuses late confirmation.

For [device restart](firmware.md#diagnose-a-router-and-regain-access), PID 1 generates a random public tag once per installed boot. The manager rejects requests for any previous tag and blocks restart during a trial or write. Every replacement manager inherits the same tag. Pages verify a different tag only on a fresh controller reading and never send a restart on reconnect. The tag grants no access.

## Publication and reconnect

1. A producer publishes a [typed event](../services/router/state.mbt). Complete public records replace previous files under `/run`. Private requests, confirmations and wireless credentials stay outside the public snapshot. Repeated values normally cause no file write.
2. The manager watches public paths and the lease file. A changed probe result, radio state or station list signals a refresh. Timestamp renewals wait for the regular sample so they do not trigger extra WAN measurements. The [feed](../services/feed/hub.mbt) coalesces bursts into one pending refresh, including changes during a read. Only network subscribers request this work. The one-second sampling cycle recovers from missed notifications. Network reads have a 500 ms timeout.
3. Each [subscription](../services/feed/subscription.mbt) retains one pending reading and compares it with the last delivered values. A new connection, changed selection or return of controller authority starts with a snapshot. Updates contain changed topics. Unchanged samples produce a heartbeat. An unavailable network reading resets the interested reader's baseline. The revision belongs to the subscription and cannot act as a configuration version.
4. The [Wasm client](../apps/dashboard/readings.mbt) publishes one validated reading to reactive selectors. A network-only update may include a new WAN rate. It preserves unrelated drafts and adds no memory sample. A gap in the subscription sequence invalidates the baseline and disables changes. After reconnect an identical snapshot can render again.

The [reactive Web guide](reactivity.md) also covers queued network changes, progress from the firmware service and the independent pre-boot event stream.

This is a current-state feed. Slow readers may skip intermediate changes. A repair counter is cumulative since that controller started. Missing health evidence is distinct from a zero count. There is no persisted event log or cross-device ordering.

## Design basis and scope

The term *device control plane* here describes local service coordination. [RFC 7426](https://www.rfc-editor.org/rfc/rfc7426.html) distinguishes decisions about packet forwarding from device management. OpenLepus combines management operations with a small set of local controllers. Linux and the daemons continue to serve traffic independently of the dashboard.

The separation of intended and operational state follows the distinction in [RFC 8342](https://www.rfc-editor.org/rfc/rfc8342.html#section-5.1.4). Time-limited confirmation borrows the rollback principle of [NETCONF confirmed commit](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4). OpenLepus uses its own local protocol.

The independent loops in [Borg, Omega, and Kubernetes](https://research.google/pubs/borg-omega-and-kubernetes/) fit services with different costs and failure modes. [Dijkstra's work on self-stabilization](https://www.cs.utexas.edu/~EWD/transcriptions/EWD04xx/EWD426.html) motivates checking both progress toward a valid state and stability once there. [Anvil, OSDI 2024](https://www.usenix.org/conference/osdi24/presentation/sun-xudong) makes the assumptions for controller liveness explicit.

For each probe above, the engineering objective is conditional. If intent stops changing, the owner keeps running, checks get scheduled, observations become reliable, competing writes stop and corrective operations eventually succeed, the resource should reach `Ready` and remain free of corrective writes until a new disturbance. The [controller tests](../services/control/reconcile_test.mbt) exercise progress, stability, ambiguous evidence, timeouts and backoff. They do not prove convergence from arbitrary failures.

The ownership boundary is one device. No Mesh membership, replication or election protocol runs in the current lab. A disconnected observer cannot revoke a node's confirmed settings.
