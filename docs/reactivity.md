# Reactive Web development

A page renders the device's latest public state. The device keeps working when every browser closes. Opening or reconnecting a page only reads state. A write requires a separate operator action.

## From a service to a component

| Responsibility | Linux | Pre-boot Rescue |
| --- | --- | --- |
| Observe or perform the operation | Network controllers, kernel metrics, firmware writer | Disk probe and installer |
| Define public data | [Topics and values](../libs/model/protocol.mbt) | [Media and stage](../libs/model/rescue/events.mbt) |
| Publish a change | [Public records](../services/router/state.mbt) or a [typed progress callback](../services/firmware/update.mbt) | [Current observation](../apps/rescue/server/events.mbt) |
| Deliver the current state | [One WebSocket per page](../apps/manager/internal/dashboard/socket.mbt) or [SSE](#read-only-event-subscription) | [One event stream per page](../platform/efi/rescue/network.c) |
| Keep a local view | [Subscription client](../apps/dashboard/subscription/client.mbt) and [signals](../apps/dashboard/readings.mbt) | [Diagnostics subscriber](../apps/dashboard/diagnostics/main.mbt) |
| Render only the affected parts | [Business components](../apps/dashboard/cards.mbt) | [Diagnostic fields and transfer controls](../apps/dashboard/public/diagnostics.js) |

A wireless trial illustrates the separation. An operator submits new settings. The manager queues the request and signals a possible change. Every subscribed editor can observe the queue, the active network, the device's deadline and the eventual result. Another operator can confirm the trial. The original browser can disconnect throughout this process. The network controller owns the decision and the deadline.

The HTTP response describes one request. A successful response can arrive after the observed state has already advanced. Acknowledgements cannot overwrite a trial countdown or a committed configuration. The wired apply response also advises the initiating operator where to reconnect. A failed request can show a localized error. No client repeats a command on reconnect.

## Compose a page

The [component catalogue](../libs/model/ui/card.mbt) identifies a component by purpose and target. The [server renderer](../libs/web/pages/cards.mbt) filters the selection by device profile, removes duplicates and preserves explicit ordering. The default router groups components by task using the [Web interface guidelines](interface.md). Each mounted component contributes its required topics to a single subscription. On the router, expanding system resources adds the memory topic. Closing the disclosure drops it and interrupts memory history.

```mbt
let cards : Array[@ui.Card] = [Settings(Wireless), Clients]
let page = @pages.Profile::Router.html(lang=En, cards~)
```

This page requests network state, uptime and maintenance. It has no dependency on a WAN card. For a read-only wireless summary, select `Radio` alone. It needs network state and uptime and never mounts the settings form. A LAN-only page requests only network state. A trend includes device identity and uptime so that its history can detect a reboot. A component mounted after the initial snapshot reads the current value immediately.

The client validates the selected topics and revision, merges a whole update, then publishes one value. Selectors compare their projected inputs. A changing byte counter leaves an SSID draft alone. A maintenance event adds no point to a memory chart. Device state drives action availability through the [shared controls model](../libs/model/ui/actions.mbt). The browser also knows when its own upload is in progress. Both conditions must permit a new operation.

The feed may coalesce intermediate observations. A [service repair](../services/control/reconcile.mbt) can complete between consecutive healthy snapshots. Its counter records that a repair succeeded. The feed cannot reconstruct the sequence of attempts. Keep historical events separate from the [evidence used to authorize changes](control-plane.md#what-the-dashboard-can-verify).

## Linux publication contract

### Read-only event subscription

The [SSE client](../apps/dashboard/subscription/events.mbt) starts by default. Open `/#socket` to compare the WebSocket client. With SSE, the page sends a same-origin `POST /api/v1/events` with a JSON [selection](../libs/model/selection.mbt) of distinct topics and an optional positive history watch ID. It reads the response through Fetch. Only the page schedules reconnects. Changing the selection or refreshing cancels the old request, disables actions and requests a complete snapshot. Late responses from earlier requests are discarded. Changing the selection alone does not break the traffic chart. A missing observation or interrupted connection still starts a new segment.

The [manager](../apps/manager/internal/dashboard/events.mbt) connects each selection to the same feed. HTTP/2 carries a continuous stream. HTTP/1.1 returns a short batch with a snapshot or unavailable state and any requested history. A batch waits at most two seconds for up to four feed frames. When history is missing it reports a null window. The final `batch-end` event lets the browser release the connection and schedule a new batch after 700 ms. This interval adds observation latency on HTTP/1.1 and brief progress updates can be missed.

Normal batch completion preserves the displayed state without extending the five-second freshness timer. Unexpected termination or an invalid sequence disables actions until a new snapshot. Only a specific `400 invalid_selection` rejection while awaiting history suspends that watch until reload. Every retry is read-only. Device deadlines continue across refresh, connection loss and manager restart.

The last batch reader stops the collector immediately. The feed may retain one raw WAN counter sample between batches. A rate still requires another device reading on the same interface within two sampling periods. Opening a continuous subscription after an idle gap starts a new baseline.

### Published topics

| Topic | Value and units | Source of updates |
| --- | --- | --- |
| `system.hostname` | Device name | Host sample |
| `system.uptime` | Whole seconds since boot | Host sample, used for device deadlines |
| `system.memory` | Total and available bytes in one observation | Host sample |
| `network.status` | Controller and storage status, ports, byte counters, optional WAN rates, leases, active settings, trial IDs and deadlines, queued action kinds, radio state, service health and boot state | Public record changes, queue notifications and periodic reconciliation |
| `system.maintenance` | Current device operation or idle, with a whole percentage when writing | Direct service publication |

The [feed](../services/feed/hub.mbt) shares one collector across readers. Its default sampling interval is one second. The collector stops when the last subscriber leaves. A maintenance-only subscription receives heartbeats and direct changes without sampling the host or the network. Network notifications wake the collector between samples. The read timeout is 500 ms. Repeated notifications coalesce. The [manager](../apps/manager/internal/dashboard/server.mbt) requests a fresh snapshot when a watcher fails and again after it reconnects. It retries after 50 ms and doubles the delay up to five seconds until a change arrives. Periodic reconciliation continues throughout. Timing depends on the producer's own observation window. A counters display cannot resolve individual packets.

The [LAN lease source](../services/router/lease_source.mbt) treats a file event as a hint to read the current table. It compares file metadata on each shared sample. It rereads the table at least every five seconds while sampled, and on every sample without a watcher. A change during the read invalidates the result. After two unsuccessful attempts the manager reports unknown lease data. A new worker generation replaces pending network values with a complete snapshot, including for a slow subscriber. The generation and process identity stay inside the manager.

The first frame for a selection is a snapshot. Each update contains changed topics relative to the last delivered values. A heartbeat carries no data. A failed reading invalidates the baseline for affected readers. A missing revision forces a new subscription. During a connection outage the last values remain visible, the page marks them stale, the chart records a gap and changes are disabled.

The [network snapshot](../services/router/snapshot.mbt) reports `controller` as `Current` or `Stale`. An absent field means the [owner's progress](control-plane.md#what-the-dashboard-can-verify) cannot be verified. Only `Current` permits changes. While the controller is unavailable the feed can still deliver device uptime and traffic. The page labels the last gateway and radio readings and keeps trial deadlines visible. When control returns, the feed sends a complete snapshot including all selected topics. The client requests a snapshot if it receives only a partial update claiming recovery. It recomputes permissions without repeating an operator command.

### Network observations

In `network.status`, `settings.wan_mode` selects `Static` or `Dhcp`. The static fields remain available for editing. Use [`uplink`](../libs/model/uplink.mbt) for the active values. In `Static` and `Bound`, it carries the IPv4 address and prefix, gateway and resolver. A bound lease also carries `expires_at` as a decimal string of seconds since boot. At the deadline the dashboard drops those values even if the last observation still says `Bound`. In `Waiting` and `Expired`, `wan.address` is empty and no gateway probe applies. LAN lease times use a separate clock.

The optional [evidence](../libs/model/evidence.mbt) in `network.status` carries `sampled_at` and individual probe times (`at`) as decimal strings of whole seconds since boot. The gateway probe records its completion time, including when it completes without a reply. Compute age against the later of the sample time and the latest device uptime. A probe dated after its sample has unknown age. A reading expires at **6 whole seconds**, allowing a normal four-second gateway probe cycle when no reply arrives. A fresh dashboard frame or a manager restart cannot renew a probe. [Controller progress](control-plane.md#what-the-dashboard-can-verify) has a separate ten-second limit.

| Source | Interpretation |
| --- | --- |
| `gateway_ping` | Match the target to the active gateway. A reply, a completed transmission with no reply and an unavailable measurement have separate results. The legacy `online` flag requires a fresh reply and a current controller. |
| `internet` | Always `Unverified` in this version. No public endpoint is probed. |
| `radio` | Inventory or access point, observation time, readiness and whether the station query succeeded. Only a fresh, ready AP with a known list and a current controller can supply live associations. Each authorized, associated MAC appears once. |
| `wired_dhcp_epoch` | Device wall time in seconds when the manager sampled the wired DHCP leases. The manager projects boot-relative deadlines onto this clock even when reusing the table. Compare the clock with each lease's absolute expiry. Zero expiry means unlimited. A missing clock leaves lifetime unknown. A failed read has no clock, whereas a successful empty table has one. |

The dashboard accepts earlier v1 snapshots without evidence. It leaves reachability, radio readiness and lease lifetime unknown in that case. An active configuration and retained lease records can still be shown. Neither adds to the association list.

### WAN rates

The [sampler](../services/metrics/traffic.mbt) pairs Linux [RX and TX byte counters](https://docs.kernel.org/networking/statistics.html) with the interface index and [boot time](https://github.com/torvalds/linux/blob/master/fs/proc/uptime.c). The shared feed computes [rates](../libs/model/traffic.mbt) as the byte difference times 8,000 divided by elapsed milliseconds. RX is download and TX is upload. The optional `traffic` value carries `at_ms` and `interval_ms` as decimal strings and both rates in bit/s. The first observation, a changed interface, counter rollback, clock reversal, failed sample or interval longer than two scheduled periods leaves the rate unavailable. A measured zero remains zero.

The [plot](../apps/dashboard/traffic_history.mbt) retains one observation per device second for up to 60 seconds. It starts a new segment after a gap. Inspecting a sample freezes one additional window. The browser continues receiving observations and trial deadlines. Returning to live view skips straight to the newest window.

### Follow an operation

Open an editor to follow a change beside its controls. A local ticket tracks submission. The manager returns an opaque `X-OpenLepus-Operation` receipt that links the request to [controller events](../libs/model/journal.mbt). Only a controller observation can establish activation, durable confirmation or rollback. A lost reply leaves the outcome uncertain. Another browser can see device activity without claiming the request. An upload also carries live maintenance progress while its HTTP request is open.

Open Diagnostics to [read the recent steps](../apps/dashboard/activity.mbt) from newest to oldest. Times are seconds since boot, displayed as durations. Filter the list locally. Scrolling away from the newest entry holds the visible rows until the reader asks for new ones. A missing writer leaves its last visible window marked stale. A new generation replaces that writer’s window. A reboot starts a new history.

Each producer keeps a [32-entry ring](../services/journal/ring.mbt). It combines consecutive identical retries and counts evictions, dropped input and publication failures separately. Only typed events and anonymous identifiers enter the ring. Keep submitted settings, addresses, client identities, questions, arbitrary output and credentials out of the log. One [writer](../services/journal/window.mbt) per process atomically publishes at most 12 KiB to a private directory under `/run`, with at most one staged replacement and at least 100 ms between successful publications.

The [history feed](../services/feed/history.mbt) follows the optional `watch` field of the current selection. One watch serves every open editor and Diagnostics. Closing the last view stops delivery. Each reader has one pending replacement. A `history` frame echoes the view ID and carries both available windows, or null if neither is available. Replies from an earlier watch are discarded. History never advances the status revision, satisfies a refresh, extends a trial or unlocks controls. A slow log reader cannot delay recording or controller decisions.

If a network snapshot is unavailable, a watching client can still receive a `progress` frame for its current view. The manager owns the write and can report its latest stage independently. This fallback carries no network data or state revision. It cannot make a stale page current or re-enable an action. A fresh snapshot restores normal delivery.

The [manager](../apps/manager/internal/dashboard/socket.mbt) rejects an unknown or malformed command with WebSocket close code `1008` and reason `Invalid dashboard command`. If this happens while a history watch awaits its first reply, the page reconnects to its regular topics and suspends history until reload. This avoids a reconnect loop. Other close codes or reasons, a stale socket and a null history reply do not disable the watch.

### Firmware progress

The firmware service publishes progress only after acquiring the change gate. It counts payload bytes written to the target slot in five-percent steps. At each step the [writer](../services/firmware/write.mbt) gives the scheduler a turn so the feed can run even when the entire request is already buffered. The Linux streaming path also yields every 8 KiB while hashing incoming blocks and reading back the written image. This gives network sampling a chance to complete within its 500 ms deadline during a large transfer. The disk format still uses 128 KiB blocks. The writer never waits for a browser acknowledgement. The browser's upload bar counts bytes sent by that browser. A read of the selected file's header belongs to the local draft and can finish while the device is busy. A new selection or submission supersedes the previous preview. Verification and boot record changes can still fail after either measure reaches 100%. The last operation belongs to the running manager and survives the absence of observers. A manager restart reconstructs boot state from the device. An interrupted request is never replayed.

## Pre-boot Rescue

Rescue has no Linux services. Its [HTTP loop](../apps/rescue/server/main.mbt) accepts a read-only `GET /events` using [server-sent events](https://html.spec.whatwg.org/multipage/server-sent-events.html). Each message contains a complete media diagnosis and operation stage. No client identity, authorization code, file contents or filename appears in a publication. A full scan requires an explicit request. A successful scan can reveal an installation form already compiled into the writable page. Read-only builds omit that form and the installer.

The virtual board reserves four HTTP request slots and two separate observers. Each request owns a bounded parser. Serving one chunk at a time lets a browser join while an upload is in progress. Only the accepted upload owns the installer. The transport retains a single latest frame of at most 96 bytes including the event envelope, copies it into lwIP for each ready reader and coalesces changes while a prior frame awaits acknowledgement. A repeated observation every five seconds supplies liveness. A stalled reader is released after fifteen seconds. Clients retry with a new snapshot. An observed restart ends the pre-boot subscription.

When both observer slots are occupied, another page can still load. Its subscription receives HTTP 503. The page disables changes, waits a second and retries. Once admitted, the new observer receives the latest snapshot, including the result of a check that completed during the wait. A failed upload module fetch leaves the static form disabled until a subsequent observation can load the client.

The stream describes current state. Fast stages can be skipped by slow readers. The original upload's response carries its own result. Both the initiating page and a second page can observe device progress independently.

## Add a reading

1. Identify the owner, the public type, units, sampling window and meaning of a missing value. Keep private request bodies inside the owning service.
2. Choose a publication boundary. Extend an existing snapshot when the values change together. Use a dedicated topic for independently changing data that would otherwise resend a large snapshot. A long-lived controller should expose recoverable state across manager restarts.
3. For a new topic, add the typed value and wire codec, subscription selection, delivery comparison, client merge and complete-snapshot check together. Exercise serialization on LLVM and Wasm-GC. Keep wire names in the [codec](../libs/model/messages.mbt).
4. Declare the component's dependencies and select the smallest view that determines its output. Use the same [typed element identities](../libs/model/ui/elements.mbt) in the renderer and Wasm bindings. The firmware subset keeps the rest of the dashboard out of the pre-boot clients. Keep local edits, focus, locale and theme separate from device state. [Localize messages and format values](i18n.md#acceptance-criteria) in the UI so each browser can render the same observation in its own locale.
5. Verify the initial snapshot, an update without a client request, a slow reader, an unchanged reconnect, a late response and an unrelated draft. Test a page without neighboring components. The [firmware tests](../tests/e2e/firmware.test.mjs) and [recovery tests](../tests/e2e/recovery.mjs) include transfers held open between blocks.

## Design references

Meteor's [publication and subscription model](https://docs.meteor.com/api/meteor.html#Meteor-publish) motivates giving each view a local copy of its selected data. Its [DDP specification](https://github.com/meteor/meteor/blob/devel/packages/ddp/DDP.md) separates method results from published changes. [Tracker](https://docs.meteor.com/api/tracker.html#Tracker-autorun) illustrates how a dependent computation follows changes to its inputs. OpenLepus uses typed MoonBit snapshots and selectors. The small set of router services fits a single local feed with bounded latest-value delivery.
