# Architecture

OpenLepus OS runs a local management service alongside a separate network controller. The [device control plane](control-plane.md) owns trials, observations and targeted repairs. Closing a browser or restarting the manager leaves forwarding active. Pre-boot recovery runs independently of Linux.

The [standalone wired image](testing.md#standalone-wired-image) and [BPI-R3 emulator](testing.md#boot-from-a-virtual-microsd-card) start the OpenLepus DHCPv4 server and DNS forwarder on first boot. The board uses the read-only SquashFS root built from the same device manifest. The manifest includes both workers and [rejects provider overrides](../services/router/state.mbt). OpenLepus Linux has run on physical BPI-R3 hardware. Full [wired first-boot acceptance](https://github.com/openlepus/openlepus/issues/13) and [physical Web Rescue acceptance](https://github.com/openlepus/openlepus/issues/14) are tracked separately.

## Architecture boundaries

![Views receive device state and submit requests. Linux and pre-boot Rescue enforce operations using portable rules and platform capabilities.](diagrams/architecture-en.svg)

Use these boundaries to design and review a feature. The [service matrix](#service-targets) describes current availability. Check the active profile before exposing a shared operation.

| Question | Contract | Example |
| --- | --- | --- |
| What does the operation do? | Define typed inputs, results, errors and any state transitions in portable MoonBit. Expose configuration, lifecycle, snapshots and events for long-running services. | A media probe decides which sectors to request and how to interpret the bytes. |
| Who invokes it? | Web, CLI, optional Shell and automation entry points translate input and present results. Enforce the operation's access policy on the device. | A diagnostic request permits reads only. Installation requires separate authorization and fresh checks. |
| What does it need? | Declare small ports for specific capabilities. The runtime supplies their implementations and owns handles, scheduling and resource limits. | A bounded block read can use a borrowed Linux descriptor or UEFI Block I/O. The standalone U-Boot profile lacks this capability. |
| How is it delivered? | Select implementations and entry points when building the image. Check the installed names and actual contents of each profile. | Linux uses hard links to a multi-call ELF. Firmware loads a separate Rescue application. |

Keep dependencies pointing toward the operation. An entry point can invoke a typed service directly or through an authenticated transport. A controller must never script an interactive command or parse presentation text. Compose adapters at startup. Avoid a universal platform interface and platform switches inside the operation.

### Device state and its projections

A **projection** selects and formats the facts a caller may see. The dashboard presents Linux state. A maintenance command can report the same observation. Before Linux boots, Web Rescue presents the firmware application's own state. Each can use a different transport and expose a different subset of operations.

| Responsibility | Owner | Example |
| --- | --- | --- |
| Intent and reconciliation | One controller for the resource compares desired and observed state and performs repairs. | A WAN lease expires. The controller withdraws expired upstream settings while LAN service continues. |
| Observations | The producer defines scope, units, sample time, freshness and missing values. | DHCP reports a lease. A station association has a different source and lifetime. Neither establishes public Internet access. |
| Operations | The device checks authorization, capability and current state. The operation owner controls progress, persistence and deadlines. | A network trial identifies its candidate and expires even with no subscriber. |
| Publication | The service exposes only authorized facts and typed results. Preserve stable codes and public arguments. | Linux sends a [snapshot and revisions](../libs/model/protocol.mbt). [Rescue events](../libs/model/rescue/events.mbt) carry the current media and operation state. |
| Presentation | A client or page renderer owns formatting, language, selection and unsaved input. | A view displays remaining time using the device deadline. A reload can discard a draft but cannot reset the trial. |

**Follow a LAN address change.** The browser submits a candidate. The device checks the request. The [network owner](control-plane.md#intent-trials-and-observations) activates the candidate and publishes the trial ID and deadline. Close the browser and restart the manager. The owner still restores the confirmed address at expiry. A reconnecting client reads a fresh snapshot without resubmitting the request. Confirmations must match the current trial and arrive before its deadline. Verify the address with an independent LAN client before checking the page.

A subscription can start [optional sampling](#live-data). Network service and recovery must continue without it. Keep private data out of snapshots and events. Put [resource bundles and formatting](i18n.md#resource-bundles) at the presentation boundary, including when an HTTP adapter renders a reply. A new language should require no change to device decisions, persistence or wire semantics.

### Choosing what to share

Start by asking which task would fail if a feature disappeared. Prefer an existing operation or a derived observation to another writer, daemon or durable record. For example, [first setup](control-plane.md#wired-ipv4-changes) uses the ordinary wired trial. A setup prompt needs no separate commit path.

Share a rule when two consumers need the same decision and agree on its failure semantics. Reuse the [trial model](../libs/model/service/trial.mbt) for wired and wireless expiry while keeping their readiness checks distinct. DNS can consume lease changes without taking ownership of DHCP state. Keep the two services independently restartable. Before retiring a path, identify its remaining consumers, compatibility obligations, replacement evidence and rollback procedure.

### Platform scope

Start with the task a user needs to complete. A profile may support the whole task, a useful subset or none of it. Record which operations, inputs, limits and permissions apply. Keep the meaning of shared results consistent, including units, freshness and errors. Allow each adapter to use its own scheduling, storage and presentation.

| Example | Common behavior | Intentional differences |
| --- | --- | --- |
| DNS | Parse questions and form answers for local records. | Linux can forward queries. Optional UEFI DNS serves recovery records only. Standalone U-Boot uses direct IP access. |
| Storage diagnostics | Interpret bytes from an authorized read. | UEFI can read supported media. Standalone U-Boot has no block port. Linux has a read adapter, with user-facing integration still pending. |
| [Maintenance commands](../services/shell/README.md) | Report the requested observation with defined units and failure behavior. | A familiar name such as `ip` can expose a read-only subset. Document supported options. Firmware can omit Linux process inspection entirely. |

Test common cases against the same fixtures, then check each profile's limits and refusal paths. An unsupported option must never silently produce a different operation or a fabricated success. Keep published command, wire and storage contracts stable during refactoring. Review a change in supported behavior separately.

Derive runtime labels and available actions from the active adapter and profile. Distinguish a missing capability, absent media, a read failure and a successfully read but unsupported layout. Carry the same facts through the initial snapshot, subsequent events and localized views. Only a successful observation can establish the layout.

### Decisions and evidence

Combine [Sans-I/O](#network-protocol-cores) with **design for verification**. Give each protocol, controller, supervisor, configuration trial and recovery operation a state owner. Use types to rule out illegal combinations. Make the same ownership explicit for resources such as pending exchanges and reserved storage.

When history matters, prefer a deterministic `step(state, event) → (new state, actions)`. The adapter owns sockets, files, clocks, timers and scheduling. It supplies input bytes, time, random values and results of effects, including persistence, asynchronous failure and cancellation. Return completions to the owner with enough identity to reject stale work. This describes the semantics. An implementation can update private state in place and emit actions without copying the state or allocating an event queue. A single pure function often suffices for a local decision.

For example, [the trial decision](../libs/model/service/trial.mbt) takes the current trial, seconds since boot and confirmation status. It selects whether to keep, persist or restore the configuration. The owner performs the save or restore, handles failure and publishes the result. The browser can preview validation, but the device repeats it against current observations.

For a state machine, write down the invariant and the legal input assumptions. Prove that initialization establishes the invariant and that every legal step preserves it. Include failed effects, timeout equality, cancellation, replacement, restart, recovery and late results. Only a complete base case and preservation argument supports a claim for arbitrary finite legal event sequences. A progress claim also needs explicit assumptions about delivery, clocks and scheduling.

Choose properties that matter to the caller. Can two clients hold the same address on one subnet? Can duplicate completion consume a reservation twice? Can a retired instance change its replacement, or a full queue grow after cancellation? Record the [verified scope and gaps](development.md#verification-inventory) alongside the production rules. A proof about a decision to release a socket still needs an adapter test that observes the release.

| Evidence | What to check |
| --- | --- |
| [MoonBit Prove](development.md#protocol-proofs) | Specify critical invariants on the production function, including boundary conditions and the allowed results on both sides. For a trial, expiration wins even at equality. Identify any payload or branch the contract leaves unconstrained. |
| [Tests and counterexamples](testing.md#refactoring-tests) | Check exact payloads such as the saved settings to restore. Exercise byte codecs, machine overflow, clock wraparound and event sequences with unit, property, fuzz and regression tests. |
| Adapter and system tests | Exercise actual I/O, persistence, cancellation and independent client behavior. Report host, emulated target and physical board evidence separately. |

### State ownership and failure isolation

For each resource identify the writer of desired state, the source and freshness of observations, and the owner of durable records. The network controller owns network intent and confirmed settings. DHCP owns its leases. The manager relays requests and snapshots. Reconnecting clients refresh observations without replaying commands.

Use a monotonic clock for elapsed time and deadlines. Specify its epoch, unit and rounding at each boundary. Preserve precision through comparisons. Keep civil time for timestamps and protocols that require it. Define restart behavior explicitly before persisting a deadline tied to a boot. Track both the configuration revision and the running instance, since a restart can reuse the same configuration. [Cancel replaced work](#io-ownership-and-cancellation) and reject late results independently.

Test failures at their own boundary. A manager restart must preserve kernel forwarding and the controller's pending trial. A failed worker needs a scoped repair and a fresh client check. Controller recovery must reconcile saved intent with observed state before replacing workers. Pre-boot Rescue has its own entry path. A disconnected dashboard alone establishes neither a forwarding failure nor a reason to enter Rescue.

## Service integration

Use [Ports and Adapters](https://alistair.cockburn.us/hexagonal-architecture/) to keep dependencies pointing toward the domain. Keep contracts simple (KISS). The [reconciler](../services/control/reconcile.mbt) illustrates the Open–Closed Principle. A new health check supplies observation and repair functions without changing the scheduler.

Prefer an embeddable library with a stable API. Keep [native bindings](#moonbit-and-native-bindings) in platform adapters. When a service needs its own process, prefer its documented control API. Confine CLI calls, generated files and output parsing to the platform adapter.

### Network protocol cores

Use **Sans-I/O** for network protocols. A protocol core can hold state, such as leases or outstanding DNS queries. It processes bounded inputs synchronously and tells its caller what to do next. This lets Linux and pre-boot firmware drive the same rules with different event loops.

**Look for reusable MoonBit Sans-I/O code first.** Evaluate a codec, state machine or complete engine at the boundary the service needs. Review the license, maintenance history, transitive dependencies and tests for malformed input, interoperability, timeouts and resource exhaustion. Replay the relevant [protocol cases](protocols.md) and measure image size and memory on each declared target. Verify a running service with an independent client before adoption. Reuse the parts that meet those requirements. Record material gaps in the issue or pull request when keeping a local implementation.

| Responsibility | Protocol core | Platform adapter |
| --- | --- | --- |
| Input | Decode messages and consume typed events, configuration, monotonic timestamps and any required random values. | Read bounded input, sample clocks and obtain randomness. Own peer identities, sockets and firmware buffers. |
| Progress | Update instance-owned state and return a reply, a request for work, a deadline or a decision to stay silent. | Schedule timers, perform network and storage operations and feed completion, failure or cancellation back to the owner. |
| Lifetime | Reject stale results and bound pending state. Retain only owned data across calls. | Release borrowed buffers, cancel outstanding work on replacement and discard replies from retired instances. |

For example, the [DHCPv4 core](../libs/model/service/dhcp/conflict.mbt) requests an address check. After sending the ARP request, the adapter supplies the send time, observed frames and receive queue status. Only a drained queue after the observation window can establish silence. Linux checkpoints lease changes before sending a reply. Web Rescue uses volatile leases.

The [DNS core](../libs/model/service/dns/dispatch.mbt) decides whether to ignore, answer or forward a question. Linux supplies current LAN names and rechecks queued lease answers before writing. Rescue supplies static records and has no upstream. Both adapters use the [DNS TCP framing rules](../libs/model/service/dns/tcp.mbt). The [firmware pump](../platform/efi/rescue/dns.c) owns lwIP buffers and passes elapsed times to the [Rescue deadline rules](../libs/model/rescue/timing.mbt).

Test transitions with packet fixtures and explicit time advances, including failed operations and late completions. Keep sleeps, socket calls, filesystem access and firmware callbacks outside the core.

### Network daemons

Name each Linux daemon after its command and keep it in its own package under [apps/daemons](../apps/daemons/). A daemon can use another service's published data through a typed interface. Keep its live state, sockets, timers and shutdown path private to its own process.

The [production](../apps/network/providers_production/main.mbt), [development](../apps/network/providers_development/main.mbt) and [maintenance](../apps/network/providers/main.mbt) entry points select one role per process. Build one multi-call ELF per Linux device profile. Install hard links under `/bin` for ordinary commands and `/sbin` for services and administrative commands. Dispatch by `argv[0]` without a `lepus` prefix. Verify [role admission](service-management.md#launch-contract) independently of the name. Keep PID 1 separate and standalone daemon builds confined to tests and migration.

The [production dispatcher](../apps/network/provider_runtime/runtime.mbt) rejects undeclared selectors with exit 64. Production links only the six service entries. Maintenance and development accept prefixed diagnostics alongside their generated diagnostic links. A selector never grants service authority.

| Command | Sans-I/O core | Linux adapter |
| --- | --- | --- |
| `httpd` | [HTTP exchange](../apps/daemons/httpd/protocol/) checks requests, constructs typed management calls, frames streaming bodies and encodes server-sent events. | [HTTP worker](../apps/daemons/httpd/) loads the device certificate and key, binds the wired TLS listener, drops privileges and opens an authenticated Unix stream to the manager. |
| `dnsd` | [DNS](../libs/model/service/dns/) selects local or upstream answers and manages cache entries, retries and deadlines. | [DNS worker](../apps/daemons/dnsd/) drives UDP and TCP, follows lease changes and replaces upstream resolvers. |
| `dhcpd` | [DHCPv4](../libs/model/service/dhcp/) owns address selection, conflict decisions, leases and reply encoding. | [DHCP worker](../apps/daemons/dhcpd/) drives packet sockets and checkpoints leases before delivery. |
| `ntpd` | [NTP](../libs/model/service/ntp/) handles packets and sample validation. | The [experimental observer](../apps/daemons/ntpd/) probes DHCP time sources on Linux. Clock adjustment and LAN serving are isolated experiments. |

The [HTTP/1.1 exchange](../apps/daemons/httpd/protocol/exchange.mbt) and [HTTP/2 adapter](../apps/daemons/httpd/protocol/http2.mbt) share the [admission policy](../apps/daemons/httpd/protocol/policy.mbt) and the bounded [local envelope codec](../apps/daemons/httpd/protocol/message.mbt). A successful admission returns a typed call and time budgets. An early manager reply ends the upload. The [event subscription](reactivity.md#read-only-event-subscription) uses a continuous HTTP/2 stream or finite HTTP/1.1 batches. The [relay](../apps/daemons/httpd/proxy/relay.mbt) validates each request on a reused connection. The [TLS adapter](../apps/daemons/httpd/transport/) supplies entropy and exchanges records with moontls. The HTTP core and admission tests run on LLVM and Wasm-GC. Web Rescue keeps its separate pre-boot HTTP implementation.

Share small [Linux helpers](../apps/daemons/internal/runtime/) for numeric endpoints, ownership locks and atomic PID publication. The [controller](../apps/network/daemon.mbt) checks each foreground child's readiness and PID and joins it on failure. Only `dnsd` keeps a control pipe open for resolver changes. Keep daemon-specific privileges, durability and recovery policies with their owners.

For a new service, declare its targets and scope, choose a protocol core, then add its adapter, [launch contract](service-management.md#launch-contract) and independent [client and process checks](../tests/service-layouts/providers.test.mjs). For example, the [isolated time server](time.md#first-implementation-linux-only) separates the clock source from the listener. Its adapter owns UDP and clock access.

### Service targets

Linux and UEFI Web Rescue share [DHCPv4 lease decisions](../libs/model/service/dhcp/) and [DNS parsing and local answers](../libs/model/service/dns/). Each runtime owns its sockets or firmware callbacks, timers and state. The [Linux comparison profiles](service-providers.md) are separate from the wired device image.

Web Rescue shares the [MoonBit server](../apps/rescue/server/) and lwIP transport across UEFI and U-Boot. UEFI loads `rescue.efi` and supplies SNP and block I/O. U-Boot starts `rescue.bin` with `go` and supplies raw Ethernet, time and console callbacks through the [standalone ABI](../platform/uboot/standalone_abi.h). [BPI-R3 QEMU](testing.md#verify-standalone-u-boot-rescue-in-qemu) verifies Linux and both firmware paths. The separate [legacy EFI loader](firmware.md#efi-recovery) starts Linux from recovery slot R.

The experimental [FreeBSD ARM64 target](../platform/freebsd/) runs httpd, Manager and Network Controller as separate processes. Both Unix socket connections reuse the MoonBit RawFdStream channel. The FreeBSD adapter checks local peer credentials against the PID holding the expected role lock and signals listener readiness through kqueue. Manager relays wired changes and reads trial status. The controller owns the deadline, replaces the virtual LAN address, updates PF NAT and restarts the OpenLepus DHCP and DNS workers. Manager can reconnect to the pending trial. The lab stores confirmations and per-subnet leases in tmpfs and has no automatic process supervisor.

The [Zephyr RTOS switch](../platform/rtos/) is a separate target: MoonBit owns switching, VLANs and service decisions, while Zephyr provides packet I/O, timers and emulated flash. Its HTTP management is unauthenticated and intended for isolated labs. It has only been verified in QEMU; no physical RTOS board has been qualified.

| Service | Linux | UEFI Web Rescue | U-Boot Web Rescue |
| --- | --- | --- | --- |
| Startup and supervision | PID 1 starts and reaps children. The network controller reconciles the active configuration. | The application owns callbacks and timers until exit. | The same Rescue loop uses standalone callbacks. |
| LAN addresses | One DHCP server per active subnet. The wired device restores its own leases from `/state`. Lab profiles can add a separate simulated WLAN. | Fixed address by default. The [optional DHCP profile](testing.md#dhcp-in-web-rescue) uses the same engine with four volatile addresses and no gateway. | Fixed address on the recovery LAN. |
| DNS | Local records and upstream forwarding on the wired LAN. Local records only on a separate simulated WLAN. | Direct IP access by default. The [optional resolver](testing.md#dns-in-web-rescue) requires the DHCP profile and answers for `rescue.test` over UDP and TCP without an upstream. | Direct IP access. |
| WAN client, routes, filtering and Wi-Fi | Static IPv4 or an in-process native DHCP client. Linux handles forwarding and packet policy. The simulated station runs only in the lab. | One recovery interface. No WAN, forwarding, radio management or simulated station. | One recovery interface. |
| Time service | [Experimental NTP observer](time.md#first-implementation-linux-only) on device images. No clock adjustment or LAN replies. | No NTP service. | No NTP service. |
| Administration and observation | Local HTTPS dashboard, live snapshots over SSE, network trials and service health. | HTTP diagnostics and server-sent events. | The same read-only HTTP diagnostics and server-sent events. |
| Firmware and storage | Installed system update, confirmation and rollback. Durable network records in `/state`. | Read-only diagnostics by default. Only the provisioned build writes supported media during installation or repair. No writes to Linux service state. | The standalone ABI provides no block I/O. The [adapter profile](../libs/model/rescue/platform.mbt) reports disk access as unavailable on the initial page and event stream. The server refuses disk checks, installation and repair. |

Keep maintenance commands and diagnostic decisions in the portable toolbox. Each runtime adapter supplies the required capabilities and each entry point exposes the tools available on its target. Use independent clients to verify the enabled services.

The read-only [media probe](../libs/model/rescue/media_probe.mbt) is a portable toolbox building block. It requests bounded sector reads and, separately, a full blank-media scan; it does not open a disk or authorize a write. The UEFI Rescue adapter executes those requests through firmware block I/O. The [Linux adapter](../services/media_probe/) accepts a borrowed read-only descriptor selected and authorized by its caller, uses positional reads, and yields between full-scan blocks. Its result is an observation that can become stale, not permission to modify media. On installed Linux, [the device adapter](../services/media_probe/installed.mbt) opens only the fixed whole-disk block device for a read-only sample. The maintenance command and HTTPS Web panel use the same typed result. Device reads use positional asynchronous I/O with a two-second operation timeout. A kernel device operation may still take longer to return. The Linux UI offers no full scan or write operation.

### I/O ownership and cancellation

Use MoonBit Async by default for Linux service I/O. Scope sockets, readers, timers and child waits to the task group that owns the current instance. Serialize writes, confirmation and rollback per resource. A role and subnet identify the intent. An instance distinguishes successive workers even if the executable and arguments repeat. Accept a result only while its instance and configuration revision are current. Cancel and join old tasks before reusing a listener. Treat cancellation separately from a failed health check.

| Linux owner | Work and limit | Overload and cleanup |
| --- | --- | --- |
| [Wired controller](../apps/network/router.mbt) | One active transition. Independent startup steps share a task group. Wired changes and restores have an 8 s apply budget. The controller checks its inbox after a 200 ms sleep. | Keep one outstanding trial. Cancel siblings on failure and wait for them before restoring the confirmed value. Preserve the device deadline across manager restarts. |
| [Wireless controller](../apps/network/wireless.mbt) | Independent 500 ms loop and 25 s apply budget. Check the subnet service before repairing the access point. | Serialize operations on the same radio. Skip disabled resources and never queue old intents. |
| [Health reconciler](../services/control/reconcile.mbt) | One check per resource. Up to three independent wired checks, ordered radio checks. Default 2 s budget including repair and readback. A [local DNS transaction](../apps/network/dns_probe.mbt) waits up to 500 ms for one reply. | Suppress overlapping checks, close the probe on every exit and back off to 30 s after a failed attempt. A timeout or uncertain owner cannot authorize a replacement. |
| [WAN client](../apps/network/wan_client.mbt) | One native DHCP session and link-bound sockets, 1.5 s per reconciliation step. | Close the old session before starting another. Reject packets from retired transactions. A changed resolver reloads the wired DNS owner. |
| [Daemon adapter](../apps/network/daemon.mbt) | One worker per active role and subnet. Stop waits at most 6 s for process exit within the enclosing operation. | Refuse conflicting identities. Close process descriptors on cancellation and exit. PID 1 reaps detached workers. Recheck ownership before repair. |

The firmware adapter uses the [existing event pump](../platform/efi/rescue/network.c). Process a bounded amount of work per pass and advance timers even without HTTP traffic. Store no firmware pointers in shared state. Disconnects, full capacity and failed sends must leave room for diagnostics and event heartbeats. Keep Linux Async, sockets, processes, threads and filesystem dependencies outside this build.

## Runtime boundaries

The BPI-R3 hardware TF images use a Linux [multi-call binary](service-management.md#current-images) with hard-link entries for the manager, HTTPS worker, network controller, DHCPv4 server, DNS forwarder and NTP observer. These are separate processes of one ELF. PID 1 supervises the manager and controller. The controller starts the HTTPS, DHCP, DNS and NTP workers.

The [standalone wired image](service-management.md#current-images) and [installed virtual device](firmware.md#choose-a-boot-path) use the same multi-call service layout. Each role has its own PID and address space. The default installed image omits Shell. The experimental [maintenance and development builds](firmware.md#installed-maintenance-profile) each select their own command catalog and ELF.

The [six test layouts](../tests/service-layouts/README.md#role-matrix) vary packaging and supervision independently. The [Plan D experiment](service-management.md#plan-d-experiment) tests direct PID 1 supervision of the controller, manager and two synthetic workers. The HTTPS worker remains a child of the controller in every layout.

| Component | Responsibility |
| --- | --- |
| [Init](../apps/init/) | Mount kernel filesystems, supervise the dashboard and network processes independently, feed the [BPI-R3 watchdog](service-management.md#bpi-r3-watchdog) and enforce the system trial deadline on installed images. Only development builds handle serial commands. |
| [Network controller](../apps/network/) | Own interfaces, forwarding, daemon configuration and persistent network settings. The lab executable also supports upstream and client roles. |
| [DHCPv4 server](../apps/daemons/dhcpd/) and [DNS forwarder](../apps/daemons/dnsd/) | Run as separate Linux workers under the network controller. DHCP persists LAN leases. DNS serves local names and forwards external queries to the configured upstream. |
| [HTTPS worker](../apps/daemons/httpd/) | Terminate TLS on the wired LAN and send typed calls and upload bytes to the local manager. Encode its event records for the browser. |
| [Manager](../apps/manager/) | Serve local assets, check management calls, translate service outcomes and publish the selected readings and history. |
| [Dashboard](../apps/dashboard/) | Render live readings and manage forms, reconnects, transfers and local chart history in Wasm-GC. |
| [Model](../libs/model/) | Share configuration, validation, public state and media formats. A separate [UI package](../libs/model/ui/) maps those types to display text and elements. |
| [Services](../services/) | Admit configuration changes, coordinate repairs, verify and write updates, collect readings and coordinate subscribers through one on-demand feed. |
| [Rescue](../apps/rescue/) | Expose diagnostics before Linux starts and install or repair supported virtual media. |
| [Platform](../platform/) | Provide Linux file manifests, kernel configuration, boot commands and freestanding firmware adapters. |

[Init](../apps/init/main.mbt) brings up loopback before launching the network owner and supervising the [Web manager](../apps/manager/guest/) independently. The manager can bind independently of LAN and radio setup. Restarting it tests management recovery. Interrupting the network owner exercises a different failure path. See [what the dashboard can verify](control-plane.md#what-the-dashboard-can-verify).

The [standalone wired image](testing.md#standalone-wired-image) starts `/sbin/network`. Its [board configuration](../apps/network/board.mbt) assigns the two Ethernet roles explicitly, selects direct boot and reports an absent radio. The lab starts `/lab`, identifies ports by fixture MAC, and supplies the simulated radio, controlled DNS record and radio forwarding rules. Both entry points use the same wired controller. Initial activation, rollback and scoped repairs keep the selected board policy.

The [Linux page builder](../apps/manager/build_pages/), host demo and [Rescue generator](../apps/manager/rescue_pages/) share the [page renderer](../libs/web/pages/). The renderer depends only on the shared model. The Linux builder runs on the build host. It emits one page per [supported locale](i18n.md#current-support) for each profile (read-only guest, router and system), one shared stylesheet and a file list for the initramfs. The guest manager selects the profile at startup. The host demo renders its read-only pages once at startup. Neither path embeds device readings or saved settings.

The browser loads its local Wasm-GC application through the typed [`browser_api`](../libs/browser_api/) package and a small generated host module. Linux and the [Rescue generator](../apps/manager/rescue_pages/) share [asset paths and media types](../libs/web/assets/). Linux reads files at startup. The generator embeds pages, resource bytes, paths and response headers at build time. Each firmware resource must fit within 16,000 bytes. Both Rescue modes load the shared browser FFI host. Only writable Rescue includes `recovery.wasm` and accepts uploads. Each server keeps its own query handling and cache policy.

The [typed browser adapter](../libs/browser_api/) exposes DOM events, bounded requests, files, upload progress, timers and resource scopes. MoonBit owns upload and preview generations, recovery authorization, diagnostic reconnect deadlines and service receipt polling. JavaScript executes browser APIs and owns their callback references. Replacing or clearing a scope removes listeners, cancels host operations and drops callbacks before aborting. Completed resources are pruned when a scope receives new work. Removed rows release their listeners. Page suspension cancels in-flight operations, and a restored page resumes observation without replaying commands.

The [Web router](../libs/web/routes/) selects the home page, logo and transfer script and separates other reads from submissions. Linux passes its full string target. Rescue passes a borrowed byte path. The manager checks roles, slots and pending changes before dispatch. [Rescue admission](../libs/model/rescue/admission.mbt) checks the complete target for writes and returns a reservation request. The [firmware session](../apps/rescue/server/route.mbt) verifies the confirmation through the platform adapter and owns the buffer only after successful allocation.

The [manager operations](../apps/manager/internal/operations/) return a decision and an optional activity ID. The HTTP adapter localizes that receipt for the initiator. A network request can be accepted while its trial is still pending. The [feed](../services/feed/subscription.mbt) delivers device observations independently of the response.

In Rescue, one [installer result](../libs/model/rescue/transfer.mbt) determines both the final upload line and the observed stage. The [upload adapter](../apps/rescue/upload/upload.mbt) acknowledges receipt before verification and reports verification before activation. An observer can miss intermediate progress and reconnect to the latest [full snapshot](../libs/model/rescue/events.mbt) without repeating a write.

### MoonBit and native bindings

MoonBit owns the application loop and calls C. C must never call MoonBit except to initialize the runtime and enter the application at startup. This applies to direct calls, function pointers and callbacks on other threads. Keep driver and library callbacks entirely in C. Copy transient input into bounded storage, define overflow and timeout behavior, and let MoonBit retrieve events and submit results.

The [Zephyr loop](../platform/rtos/zephyr/loop.mbt) drives forwarding and management from one thread. The [Rescue pump](../apps/rescue/server/pump.mbt) handles timers, event streams and at most one incoming frame per turn. Only the outer loop selects HTTP requests. Media scans yield every MiB and component readback yields every 128 KiB in the DNS recovery profile, so the installer retains exclusive ownership while networking progresses. The [CI check](../tools/native-boundary.mbtx) allows only bootstrap symbols.

Prefer the MoonBit standard library, then an existing package that meets the [target's constraints](#service-targets). Keep [mount policy](../services/linux/mount.mbt), [request and event deadlines](../libs/model/rescue/timing.mbt), [slot selection](../platform/efi/loader/boot.mbt), [installation order](../apps/rescue/installer/install.mbt) and update validation in MoonBit.

| Choice | When to use it | OpenLepus examples |
| --- | --- | --- |
| Pure MoonBit | Parse and encode packets, convert byte order and make protocol decisions in the [Sans-I/O core](#network-protocol-cores). Avoid a native call for each field. | [DNS word reads](../libs/model/service/dns/name.mbt) and [DHCPv4 option decoding](../libs/model/service/dhcp/options.mbt) |
| Direct FFI | Bind a stable native symbol with `extern "C"` when the adapter can verify the argument widths, layout and borrowing rules on every supported target. Share bindings for scalar values and borrowed buffers. | [Linux clocks](../services/linux/clock.mbt) and [DHCP socket operations](../apps/daemons/dhcpd/link.mbt) |
| Thin `.c` wrapper | Use native headers for complex layouts, macros or `ioctl` requests. Keep callbacks, immediate `errno` capture and special execution rules close to the platform API. Return results to MoonBit for policy decisions. | [PID 1 signals and interface setup](../apps/init/linux.c), [UEFI services](../platform/efi/loader/platform.c), [lwIP callbacks](../platform/efi/rescue/network.c) and [direct EFI handoff](../platform/efi/rescue/boot.c) |

Both native paths use MoonBit's [foreign function interface (FFI)](https://docs.moonbitlang.com/en/latest/language/ffi.html). Document who owns each buffer or descriptor, how long a borrow lasts and who releases resources on error or cancellation. Check bounds where code accesses raw memory or a device. Before replacing an adapter, verify the affected images and compare their sizes.

#### BPI-R3 measurements

The [BPI-R3 emulator](testing.md#boot-from-a-virtual-microsd-card) ran three ARM64 LLVM release builds based on [`b2cd0b7`](https://github.com/openlepus/openlepus/commit/b2cd0b7e020a33b62d7cf1dd18a9a665d93ac36a) under QEMU TCG. Only the 16-bit DNS and 32-bit DHCP field reads changed. The parsers used MoonBit shifts, direct calls to `ntohs` or `ntohl`, or C wrappers around the same functions. All three shared the Linux I/O path.

In a separate 32-bit byte-swap loop, LLVM emitted an inline `rev` for MoonBit. With inlining and tail calls disabled for the wrapper, the extra C call cost a median 21.7 ns per iteration over direct FFI across 12 paired blocks. The median times to parse a DNS query were 5.05 µs in MoonBit, 5.62 µs with direct FFI and 5.94 µs with the wrapper. No variant consistently led in end-to-end DNS throughput. UDP loopback compared only direct and wrapped calls, with no consistent advantage for either.

For DHCP INFORM, wrapper throughput was 32.1% below MoonBit in the longer separate-image runs (median of three paired changes). When one daemon selected the read path per request, the median change was +0.9% across 12 blocks, ranging from −42.4% to +36.2%. The cause of the difference between images remains unresolved.

For a performance change, rotate the order of equivalent workloads and check the results for correctness. Measure the operation separately from client throughput and tail latency. Use QEMU to compare implementations and verify capacity claims on physical hardware.

### Linux process ownership

The [supervisor](../apps/init/supervisor.mbt) keeps the executable, optional role argument and privilege policy together for every launch attempt. PID 1 tracks the child separately and waits for its exit before starting a replacement. The comparison fixtures keep their own argument lists; the native WAN client runs inside the network controller.

Init and the network controller use the same [Linux operations](../services/linux/) for mounts and process signals. The [daemon adapter](../apps/network/daemon.mbt) checks the expected role, opens a process descriptor and checks the role again before delivery. It closes the descriptor on every path. A child that exits during shutdown needs no further signal. A conflicting identity stops the operation.

## Router startup

The [network owner](../apps/network/router.mbt) uses a directed acyclic graph (DAG) for [wired activation](../apps/network/wired.mbt). Each arrow is a prerequisite. A task group waits for all required work and cancels its remaining tasks on failure.

The owner uses the typed netlink adapter to add a validated IPv4 address, enable each wired interface, [clear addresses and supported WAN routes](../services/netlink/cleanup.mbt), and set the default gateway. It validates cleanup plans before making changes and verifies acknowledged changes against fresh snapshots. Unsupported WAN routes or interface address families stop cleanup rather than being silently removed. A failure can leave a partially applied change; existing trial restoration and WAN cleanup reconcile it. This depends on the controller being the sole WAN route writer: a route's kernel protocol and attributes cannot prove which process created a matching route on the same interface.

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
    Ready --> Data[Mount user data on the direct layout]
```

The first owner starts with fresh interfaces. A [replacement owner](control-plane.md#controller-interruption) checks existing mounts and reuses the port, listener and address cleanup used for rollback. Each port drops its old addresses before receiving its replacement. A failed activation cannot publish a new trial. The [ordering tests](../apps/network/startup_wbtest.mbt) hold back dependencies and inject failure without relying on wall-clock speed.

The [WAN client](../apps/network/wan_client.mbt) starts discovery after wired readiness. Its typed state machine and link-bound sockets belong to one controller session. Only the network owner can validate and apply a lease. Replacement closes the old sockets and creates a fresh transaction. The separate LAN peer and simulated station still configure their own interfaces.

Give a new task only the prerequisites it needs. Keep optional work and external replies out of the path to [wired readiness](testing.md#router-startup). Independent processes can use different cores. MoonBit tasks can overlap I/O on one core. CPU work, storage contention and additional required dependencies can still increase startup time. Measure the affected milestone on both single- and multi-core guests.

## Clock synchronization and time service

The [clock assessment and design](time.md) defines the upstream synchronization and LAN service boundary. The experimental Linux `ntpd` worker probes WAN DHCP sources in observation mode. Only the isolated ARM64 test links the clock adjustment adapter and enables LAN replies. Management publication and the full L2 quality contract remain pending.

Preserve boot-time lease and trial deadlines and keep first wired access independent of accurate UTC. Before enabling clock adjustment, qualify the pinned Async timer behavior during forward and backward clock changes. The upstream owner will publish typed time quality independently of the manager. LAN `ntpd` will consume that state through a Sans-I/O core and a Linux adapter, as a separate process in the multi-call binary. L2 in the Roadmap owns the prerequisite clock work and L2.1 owns LAN service.

## Live data

The [reactive Web guide](reactivity.md) explains how services publish state, how pages select subscriptions and how the browser handles command replies, gaps and reconnection. Pre-boot Rescue uses the same current-state model with a small server-sent event stream. Both surfaces follow the [Web interface guidelines](interface.md).

The [metrics package](../services/metrics/) reads Linux kernel counters. A [feed](../services/feed/) starts collecting on demand with a default interval of one second. Each page sends a [read-only selection](reactivity.md#read-only-event-subscription) and reads SSE over HTTP/2 or short HTTP/1.1 responses. A snapshot establishes the current revision. Updates carry changes and a heartbeat signals liveness. A failed sample is distinct from a numeric zero.

The network owner [publishes public records](../services/router/state.mbt) independently of browser demand. Changes wake subscribed network readers between ticks. A separate [private progress record](../services/router/progress.mbt) lets the manager check the owner when collecting a reading or admitting a change. The [reactive client](../apps/dashboard/readings.mbt) uses [mizchi/signals](https://mooncakes.io/docs/mizchi/signals) to update each card only when its inputs change.

The network overview shows the last minute of [WAN rates](reactivity.md#wan-rates). On the router dashboard, the browser subscribes to memory readings when the operator opens System resources. It keeps up to 15 minutes of memory history with one, five and fifteen minute views. Interruptions leave gaps. Memory is counted in bytes and displayed in binary units. Uptime is measured in seconds.

## Local network

The isolated lab connects three ARM64 guests. An upstream serves a controlled HTTP origin, the router forwards and translates traffic, and a client obtains an address and DNS through DHCP. The router also hosts two simulated radios. The station runs in its own network namespace.

The [wired adapter](../apps/network/wired.mbt) sets addresses and starts the HTTPS worker on the active LAN address. The [forwarding adapter](../apps/network/forwarding.mbt) manages its own nftables table. The [DHCP and DNS adapter](../apps/network/dns.mbt) starts the two OpenLepus workers on the wired device. The lab’s combined reference profile starts one dnsmasq instance per local subnet. The [radio adapter](../apps/network/radio.mbt) manages hostapd and the simulated station. Wireless and upstream peers do not receive management access.

The controller keeps confirmed settings on a separate filesystem. The manager passes validated trial requests to the controller. Confirm wired changes at the new management address before the deadline. Wireless and wired trials have independent state. The controller restores unconfirmed changes after 30 seconds, even if the page reloads.

## System storage

### Mounts and writes

The [Compact SD image](bpi-r3-hardware.md#compact-sd) boots from read-only SquashFS with tmpfs mounts for `/run` and `/tmp`. Direct Linux lab guests mount the same filesystem type from a read-only SCSI disk. Their writable state stays on virtio-blk.

| Owner | Location | Lifetime and recovery |
| --- | --- | --- |
| [PID 1](../apps/init/main.mbt) | `/dev`, `/proc`, `/sys` | Mount devtmpfs, proc and sysfs once on the final root. A bootstrap that mounts its own devices must avoid a second mount on the final `/dev`. |
| [Network controller](../apps/network/board.mbt) | `/state` | Mount ext4 from `/dev/vda` on direct `virt` boots, `/dev/mmcblk0p8` on the [BPI-R3 microSD image](../apps/network/board.mbt) or `/dev/vda2` on installed images. Require the expected mount before reading network settings. Preserve confirmed records across reboots. |
| [OpenLepus LAN DHCP worker](service-providers.md#lease-recovery-and-reservations) on Linux | `/state/dhcp-lan.v1` and its initialization marker | Hold a descriptor to the mounted volume. Commit bindings, old-address holds and quarantines across restarts. Keep the controller's confirmed reservations in `/state/settings`. |
| Network controller on the direct layout | `/data` | Mount user data from `/dev/vda1` with `nodev,nosuid,noexec,noatime` after wired startup. The legacy EFI layout uses this partition for boot files instead. |
| Controller, manager and services | `/run`, `/tmp` | Keep requests, observations, lease reports, PID files, generated configuration and temporary files in volatile storage. The [WAN resolver list](../apps/network/dns.mbt) lives in `/run/wan.servers`. The [policy adapter](../apps/network/forwarding.mbt) stages firewall rules in `/run/rules`. |
| Image builder and lab fixtures | `/etc` | Provision the [wired identity](../platform/linux/wired-identity.list) separately from the system tree. Preserve file modes and owners. Resolver writes by the simulated station and peers need their own volatile files. |

If the settings disk is missing, the owner exits and PID 1 retries. Never save settings in the uncovered mount directory. A readable, read-only volume can supply the last confirmed configuration. A failed save leaves the [trial deadline](control-plane.md#interrupted-saves) in force.

For a factory reset, the [firmware service](../services/firmware/update.mbt) requests a reset by writing `/state/reset`. The controller removes both sets of network records and synchronizes their directory before removing the marker and synchronizing again. An interrupted reset can repeat the cleanup. Device identity, user files and system slots survive.

## Streaming updates

On the Direct EFI image, [pre-boot Rescue](../apps/rescue/installer/stream.mbt) and the [Linux firmware service](../services/firmware/stream.mbt) accept the same signed `.olup` package. The browser previews the header and sends the file. The device chooses the destination slot. A [shared verifier](../libs/model/rescue/stream.mbt) checks each block against the signed manifest and returns its offset within the slot. Rescue reuses an upload buffer, and the [HTTPS worker](../apps/daemons/httpd/proxy/relay.mbt) forwards the request body as it arrives.

An initial installation requires an approved blank disk or a matching interrupted installation. After installation, repairs and signed OpenLepus updates target the inactive slot. Both paths read back the kernel and SquashFS root and verify their hashes before updating the boot records. A one-shot boot request lets the router try the new system while retaining the confirmed slot. See [firmware and recovery](firmware.md) for the disk layouts and test procedures.
