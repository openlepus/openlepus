# DHCPv4 and DNS provider review

The [standalone wired image](testing.md#standalone-wired-image) starts the OpenLepus LAN DHCPv4 server and DNS forwarder. The isolated comparisons below use combined dnsmasq 2.91-r1 as a reference. Hardware qualification remains open. Web Rescue keeps its fixed address. Its optional local DNS profile requires the recovery DHCP service.

| Role | Observed behavior | Remaining limitations |
| --- | --- | --- |
| LAN DHCPv4 | Durable recovery, reservations, identifier echo, split options, short leases and [occupied-address avoidance](#address-check-follow-up) worked on the tested link. | Silent devices can still conflict. Cold-start delivery and physical links need more evidence. |
| DNS | Local names, cache reuse, alternate selection, role replacement and offline management worked. | Each burst of 40 simultaneous misses returned eight SERVFAIL replies. The worker also used substantially more CPU at idle. |
| Recovery DHCPv4 | A directly attached client obtained a short lease. An active static peer kept its address and the fixed-address browser path survived exhaustion. | Four volatile leases cannot carry the Linux pool across a restart. Physical link behavior remains unverified. |
| Recovery DNS | A client reached the page and event stream by name while Linux was absent. | The single local record, frame budgets and fixed listener capacity are specific to the recovery link. No hardware run established headroom. |

## Matched Linux runs

These original runs predate the [address check follow-up](#address-check-follow-up). Keep the earlier conflicting offers and latency measurements as a baseline.

To reproduce these measurements on older guests, use the [historical driver and observer](https://github.com/openlepus/openlepus/blob/ab87d815a7abc3fa026f4a9d1ff2c765c1258337/tests/service-bench/README.md). Those guests publish `/run/wired-health`. The current probe reads only `/run/observations/wired-health`.

The [workload and manifests](../tests/service-bench/README.md) use the programs from [the reviewed revision](https://github.com/openlepus/openlepus/commit/c571fa046c5cfff37862509666cd8eeb763a4dd3). Its tree matches [the squash commit on main](https://github.com/openlepus/openlepus/commit/0fb83ee0f09e4681122cc19472e24b37ff463c8f). The separate-executable images use one Cortex-A57 vCPU, 256 MiB, QEMU 10.0.13 under TCG, fresh state per boot and no simulated radios. The controller keeps its 200 ms wait. All profiles use the same kernel and common root within each series. The measured root includes dnsmasq even when both OpenLepus workers run. The only added executables are the selected standalone workers. No other local build or guest ran during the timed series.

| Profile | DHCP owner | DNS owner | Provider processes | Public root SHA-256 prefix | gzip bytes | Growth vs split |
| --- | --- | --- | ---: | --- | ---: | ---: |
| A · combined | dnsmasq | same process | 1 | `11367e44d90539` | 7,672,547 | 0 |
| B · split | dnsmasq | dnsmasq | 2 | `11367e44d90539` | 7,672,547 | 0 |
| C · dhcp | lepus-dhcp | dnsmasq | 2 | `f24a84c148df62` | 8,064,014 | 391,467 |
| D · dns | dnsmasq | lepus-dns | 2 | `c760041818ed0b` | 8,149,761 | 477,214 |
| E · native | lepus-dhcp | lepus-dns | 2 | `99e907a8bd27a` | 8,540,490 | 867,943 |

Kernel `76f4d3f841c0b6`, configuration `929299ea5ba4d1`, controller `761432b6325632`, counted root `e5557777af58a3` and observer `035298fd05e183` are SHA-256 prefixes. The DHCP and DNS worker ELF prefixes were `75837889a8377f` and `870242556cd210` in both series. Package sizes use the plain public root at gzip level 1 without an identity, observer or loop counter. The observer verified role arguments, executable, parent, PID file and pool at each sample. A measures the development baseline. B separates the cost of a second process. C and D change one role relative to B. E tests their interaction.

### Control plane and resource use

The wired series rotated `ABCDECDEABEABCD`. Each of 15 boots contributed a 60 s idle interval, 20 confirmed pool changes and one additional unconfirmed change. All 300 confirmations and 15 deadline rollbacks restored the expected state. The client checked the first local TXT answer after each publication. Report medians for idle readings and maxima across sampled peaks. Provider PSS counts each DHCP or DNS process once. Whole-guest usage includes the observer and is total memory minus available memory. Sampling cannot establish an absolute peak.

| Profile | Guest idle / max KiB | Provider PSS idle / max KiB | Controller wait returns/min | Worker voluntary switches/min | Worker CPU ms/min |
| --- | ---: | ---: | ---: | ---: | ---: |
| A | 32,852 / 44,152 | 621 / 788 | 276 | 28 | 20 |
| B | 32,992 / 44,376 | 802 / 942 | 274 | 28 | 20 |
| C | 33,840 / 45,316 | 1,397 / 1,519 | 274 | 88 | 120 |
| D | 34,116 / 45,564 | 1,686 / 1,789 | 273 | 1,069 | 2,810 |
| E | 34,964 / 47,436 | 1,844 / 1,848 | 270 | 1,182 | 3,060 |

All variants fit the [review limits](service-providers.md#provider-review-criteria) of 4 MiB guest growth and 1 MiB compressed growth per replaced role. Median controller wait counts were within 10% of B. Main-thread voluntary context switches are a separate process-level observation. In D, the DNS worker accounted for about 1,069 switches per minute. The increase in idle CPU use warrants a separate measurement of lease observation, status publication and scheduling. The data do not identify a single cause.

Each latency column below uses the nearest-rank p95 of 60 matching operations per profile except the last column, which reports the largest of three rollbacks. Time starts at request delivery in the guest. First controller open measures request observation. TXT includes activation and the response drain. It can take longer even if the controller saw the request promptly.

| Profile | Trial open ms | Confirm open ms | Trial to TXT ms | Confirm to TXT ms | Max deadline to TXT ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| A | 194.21 | 184.87 | 896.44 | 237.29 | 498.00 |
| B | 190.67 | 177.45 | 900.58 | 247.49 | 359.61 |
| C | 200.99 | 203.05 | 1,022.98 | 249.63 | 567.09 |
| D | 193.34 | 205.43 | 1,037.17 | 252.06 | 495.74 |
| E | 197.46 | 186.60 | 1,088.50 | 242.40 | 630.54 |

Both open times stayed within the allowed increase over B, the larger of 20% or 10 ms. E took 20.9% longer than B from trial delivery to a verified TXT reply. This is a user-visible difference beyond the request-observation metric. The largest trial-to-TXT sample was 1,133.35 ms against the 8 s wired apply budget. With the original controller binary, A and B also completed 20 confirmations and a rollback each. Their median trial-to-TXT times were 819.03 and 787.49 ms. One boot each cannot isolate the effect of the counter.

### Client latency and overload

The [independent client](../tests/service-bench/client.test.mjs) used the uninstrumented admin root on a private wired LAN so it could stop workers. Boot order was `ABCDEBCDEACDEAB`. Each boot made 20 sequential acquisitions, 20 unicast renewals and 20 cold UDP queries followed by the same 20 names from a different client. Each name reached the isolated upstream once. All 300 acquisitions, 300 renewals and 600 routine DNS queries succeeded. Each cell shows p50 / p95 in milliseconds over 60 operations.

| Profile | DISCOVER through ACK and gateway ARP | Renewal | DNS miss | DNS hit |
| --- | ---: | ---: | ---: | ---: |
| A | 6.130 / 3,578.093 | 1.592 / 6.232 | 0.789 / 2.465 | 0.259 / 0.494 |
| B | 4.641 / 3,054.840 | 1.323 / 3.396 | 0.827 / 2.225 | 0.324 / 0.868 |
| C | 11.925 / 49.937 | 0.586 / 0.846 | 0.790 / 3.443 | 0.292 / 0.432 |
| D | 8.081 / 3,048.225 | 1.117 / 3.753 | 2.287 / 6.671 | 0.670 / 1.223 |
| E | 15.574 / 58.434 | 0.738 / 1.565 | 2.437 / 11.061 | 0.587 / 2.239 |

These p95 results met the allowance relative to B. The largest DNS miss increase was 8.836 ms. An [earlier run with concurrent builds](https://github.com/openlepus/openlepus/issues/110) exceeded it by 1.755 ms. The wide DHCP spread in A, B and D makes a single cold acquisition different from the median of a batch. At this revision the candidates skipped a check that the reference performed.

**Occupied address.** A static peer used a pool address unknown to the lease table. A, B and D probed it in all nine boots. The peer sent an ICMP reply and a different address was offered after 3.019–3.378 s. C and E offered the occupied address in all six boots after 5.434–8.048 ms with no observed echo request. The second client stopped before REQUEST. Client conflict detection and DECLINE remain important, even with a server check.

**Cache and concurrency.** The pinned reference uses the [dnsmasq default](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html) of 150 names. The [candidate](service-providers.md#moonbit-dns) stores up to 128 responses of at most 4,096 bytes each. These are different units. Neither limit was filled by the routine workload. Each candidate permits 48 UDP tasks and 16 TCP clients sharing 32 upstream slots.

The fixture held upstream replies for about 350 ms, first with one miss and then with 40 distinct misses. A local TXT and a previously cached answer were requested during each hold. The single misses all succeeded. During the bursts, there were up to 42 outstanding requests at the client, including the two controls. The table totals three bursts per profile. The peak counts held requests at the upstream. Internal queue depth was unobserved.

| Profile | Upstream peak | Correct / 120 | SERVFAIL | Late / missing | Max local / warm ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| A | 40 | 120 | 0 | 0 / 0 | 59.405 / 62.654 |
| B | 40 | 120 | 0 | 0 / 0 | 45.204 / 45.792 |
| C | 40 | 120 | 0 | 0 / 0 | 36.999 / 37.111 |
| D | 32 | 96 | 24 | 0 / 0 | 55.040 / 55.182 |
| E | 32 | 96 | 24 | 0 / 0 | 70.131 / 70.391 |

All controls completed before release and within 500 ms. Every burst reply arrived within 2 s, including each error. The fixture allowed another 500 ms for late replies. A fresh miss succeeded after each hold. Preserve those successes and the overload errors separately when sizing the service.

### Worker interruption

On each boot the controller stopped the DNS worker and later the DHCP worker. The client sent TXT and renewal probes at approximately 125 ms intervals with a 500 ms deadline. The cells count successful probes / attempts over three boots. All unsuccessful probes had no reply during observation. No late reply was seen. The final two columns measure the longest time from acknowledged exit to a successful reply to a new probe for the stopped role. They include sampling delay.

| Profile | DNS stop · TXT | DNS stop · renew | DHCP stop · TXT | DHCP stop · renew | DNS ms | DHCP ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| A | 15 / 40 | 15 / 40 | 14 / 17 | 14 / 17 | 1,935.3 | 357.8 |
| B | 14 / 19 | 19 / 19 | 15 / 15 | 13 / 15 | 402.2 | 148.7 |
| C | 12 / 29 | 29 / 29 | 17 / 17 | 13 / 17 | 871.6 | 195.1 |
| D | 14 / 46 | 46 / 46 | 18 / 18 | 13 / 18 | 1,939.5 | 404.5 |
| E | 14 / 23 | 23 / 23 | 17 / 17 | 12 / 17 | 564.4 | 196.8 |

Only the stopped PID changed in B–E. All peer probes succeeded. A lost both roles together. Every DNS replacement had to fetch the cached name again. After DHCP replacement, only A needed to refetch it. A cold boot always loses the in-memory cache. The counts cover the observed interruption windows and cannot predict an outage rate.

### Service layout and recovery coverage

The [shared service ELF](../tests/service-layouts/providers.test.mjs) passed the same client journey in C, D and E. Network, management and candidate workers had distinct PIDs on a single service inode. The observer verified worker parents, argument roles and reaping. Stopping each of the four configured candidate processes across those profiles left its peer's identity intact. A peer probe succeeded after reaping. After replacement the client renewed its original address and got a local TXT answer. An independent ARM64 client used the assigned DNS server over TCP in D and E. Keep these functional checks separate from the timing tables when [comparing layouts](../tests/service-bench/README.md#handoff-to-mc2).

The [Linux guest suites](../.github/workflows/guest.yml) cover the development baseline and isolated test profiles. The [routing cases](../tests/e2e/host/routing/) exercise wired-only boot and a simulated radio lab, including management before WAN access, DHCP renewal and expiry, resolver changes, service repair and renewed access after WAN return. [Interrupted trials](../tests/e2e/browser/routing/interrupted.mbt) check controller and manager replacement, stale confirmations, automatic rollback and observer reconnects. These are functional checks with different profile subsets. The [loopback resolver](../tests/e2e/host/lan/dns_forwarder_test.mbt) covers cancellation, stale responses and a generation change without relying on a public resolver. No radio, physical board or host latency sample enters the wired tables.

## Follow-up on idle DNS cost

The wired DNS worker watches the directory containing the lease table. Even if the watcher filters out a health report, creating and renaming files alongside the leases makes it scan the directory. Both the worker and the controller now [publish inside an ignored subdirectory](service-providers.md#moonbit-dns). A [watcher test](../services/router/dns_wbtest.mbt) checks that repeated publications avoid the scan while both in-place lease writes and table replacements still reach the reader.

Separate diagnostic builds isolated the interaction in D. Over a single 20 s idle interval per build, the original DNS worker used 1,010 ms of CPU time. Omitting the worker's periodic report reduced this to 520 ms. Omitting lease observation alone reduced it to 100 ms. With both omitted, the remaining listener and timer work used 20 ms. These exploratory readings overlap. They cannot be added to estimate a saving. The measured change below keeps both functions enabled.

For the repeat, start from [the tree before the DHCP delivery change](https://github.com/openlepus/openlepus/commit/4e7fdd55421d7788f89115e138eb794c20c4ca87) with only the DNS report changes in `services/router`. Use the same [counted guest setup](../tests/service-bench/README.md) and set `CURRENT_CHECKOUT` to the absolute path of a checkout containing the MoonBit launcher. From the historical tree, run `moon run "$CURRENT_CHECKOUT/tools/e2e.mbtx" -- bench-run counted reliability BDEDEBEBD 60 20 1`. This retains the relative order of B, D and E from the original run. The kernel, observer and DHCP worker hashes matched the earlier series. The new DNS worker hash starts with `21ae3f99bf92`. No other local build or guest ran during the repeat.

Each cell gives the earlier median and the repeat median across three independent 60 s idle windows per profile. Switches count voluntary context switches on the DNS main thread. PSS measures the DNS process at the end of the window. The final column covers CPU time for both providers.

| Profile | DNS CPU ms/min | DNS switches/min | DNS PSS KiB | Provider CPU ms/min |
| --- | ---: | ---: | ---: | ---: |
| B · split | 20 → 20 | 28 → 28 | 426 → 412 | 20 → 20 |
| D · dns | 2,810 → 2,340 | 1,069 → 893 | 1,072 → 1,152 | 2,810 → 2,340 |
| E · native | 2,960 → 2,390 | 1,122 → 930 | 1,080 → 1,152 | 3,060 → 2,480 |

DNS CPU time fell by 17% in D and 19% in E, with 80 and 72 KiB more DNS PSS respectively. Both remain well above the split reference. Other changes in `/run` can still trigger scans. The one-second ownership and metadata check, five-second full refresh, health publications and six-second expiry remain in effect. Controller wait returns per minute were 277, 275 and 274 in B, D and E with the same 200 ms wait. All 180 confirmations and nine deadline rollbacks restored the expected state. These emulated results do not establish hardware savings or justify changing upstream capacity.

## Controller reports and idle DNS

The DNS worker subscribes to wired lease changes even with the dashboard closed. The pinned SDK's recursive watcher can enumerate the entire parent directory after a rename, before it knows that the changed file is irrelevant. The controller replaced three more files alongside the leases during ordinary operation. The main loop renewed `network-progress` at most once per second. Gateway probes renewed `link` and the health reconciler renewed `wired-health`. The [controller now stages and replaces these records](control-plane.md#what-the-dashboard-can-verify) inside `/run/observations/`. Both watchers ignore that directory. Changes in the actual probe result still wake the manager.

The [host regression test](../services/router/dns_wbtest.mbt) counts visits to a sentinel entry during directory scans separately from the events delivered to the reader. After initialization, nine controller renewals and eight DNS publications caused zero scans. An in-place lease write still reached the reader. Repeating the same write after replacing a file at each of the three old paths produced a scan in each case, with only the lease change delivered. An atomic lease replacement also triggered a scan and delivered the change. These are controlled operations on a temporary filesystem. Consecutive renames on a running guest can coalesce.

The [lease reader](../services/router/lease_names.mbt) still checks the lease table, active settings and PID file metadata every second, plus storage status for native DHCP. It verifies the PID and process start time even on a cache hit. [Sixty simulated one-second samples](../services/router/lease_names_wbtest.mbt) of an unchanged source produced 12 full reads including the initial load. A change forced a read before the next refresh. Name authorization still expires after six seconds without a fresh source or earlier at the lease deadline. The worker still [publishes counters](../apps/daemons/dnsd/monitor.mbt) once per second and the controller still issues local TXT checks. The UDP listener, TCP accept loop and resolver control pipe wait for input. Upstream deadlines run only during an exchange. This comparison measures the cost of changing the publication locations. It cannot assign separate CPU times to those remaining operations.

### Cost of individual operations on the host

Temporary white-box probes measured process CPU time with Linux `CLOCK_PROCESS_CPUTIME_ID` on x86-64, using the debug LLVM build. Each row is the median of three batches after a warm-up call. D used an empty dnsmasq lease file and E an empty 51-address pool with ready storage. The owner was the test process. For full reads the probe read its command line and supplied the corresponding fixture arguments to the role check. These measurements include Async worker threads. The rows overlap and cannot be summed or converted into ARM64 guest costs.

| Operation | Repetitions per batch | D CPU ms | E CPU ms |
| --- | ---: | ---: | ---: |
| File metadata alone | 60 | 3.26 | 5.05 |
| PID file and process identity alone | 60 | 12.81 | 14.93 |
| Cached lease snapshot including metadata and owner checks | 60 | 19.41 | 17.61 |
| Forced reread including active settings, authorization and final checks | 12 | 12.81 | 12.81 |

For 60 publications each, the DNS worker's counter report took 22.08 ms and the controller's DNS check report took 21.33 ms. These batches exercised process identity, uptime, JSON encoding and atomic publication. Sixty writes are a common workload for comparing the two paths. Their production schedules differ.

With 20 extra files under the temporary root, each of 20 progress replacements was followed by one in-place lease write and a wait for its notification. Median CPU time for the batch was 10.06 ms at the old location and 7.28 ms in the subdirectory. Including warm-up, both locations delivered 61 useful changes. There were 61 directory scans at the old location and zero at the new one. In a separate loopback control, the [UDP and TCP listeners](../apps/daemons/dnsd/server/server.mbt) with no traffic, no reports or lease reader and five one-second timer waits used a median 96 µs of process CPU over five seconds. An idle listener alone did little work in this control.

### Measurement and budget

Use [the same historical driver and observer](https://github.com/openlepus/openlepus/blob/ab87d815a7abc3fa026f4a9d1ff2c765c1258337/tests/service-bench/README.md#idle-dns-comparison) on [the baseline](https://github.com/openlepus/openlepus/commit/8d6ae95ad484799088522563c5d9ab5442216350) and the candidate. Rotate `BDEDEBEBD` on one isolated Cortex-A57 vCPU under QEMU TCG with 256 MiB. Each series has three fresh 60-second windows per profile. The wired LAN, separate executables, 200 ms controller wait, upstream capacity and workload stay fixed. Run the unattended series and the single-dashboard series separately, without competing local builds or guests. Measure ordinary and delayed DNS transactions on the isolated client fixture.

Before comparing the candidate, set a **median DNS worker budget of 600 ms per minute** for D and E independently, both unattended and with one dashboard open. This allocates one percent of one emulated CPU to idle DNS while retaining the ownership, expiry and health checks. It is an engineering target for this topology. Report controller and worker CPU separately and their sum per boot to detect work shifted between processes. Apply the [provider limits](service-providers.md#provider-review-criteria) against the split reference within each series. Keep the dashboard's own manager cost and sampled memory maxima separate. The results cannot establish a hardware budget or qualify another LAN or the firmware resolver.

### Results on the wired guest

**The DNS CPU target remains unmet.** With no dashboard, median DNS CPU fell by 12.5% in D and 33.2% in E. With a live browser it fell by 11.0% and 27.0%. Each managed boot received 59–60 updates on one connection. The controller and DNS together saved only 20 ms/min in D in both series. In E the combined saving was 830 ms/min unattended and 220 ms/min with a dashboard. The manager also did less work, including in B. Three boots show variability, especially for the baseline. They cannot isolate every source of delay or establish a board-level gain.

B runs separate dnsmasq processes, D replaces DNS and E replaces both services. Each process cell gives median CPU ms/min, PSS KiB and main-thread voluntary switches/min. The DNS CPU range spans all three boots. The sum is the median of the per-boot sums. Wait returns count the controller loop over the idle minute. Guest figures are median idle and maximum sampled used KiB over the run, including setup and any trials.

| Revision | Dashboard | Role set | DNS | DNS CPU range | Controller | DNS + controller CPU | Manager | Wait returns | Guest idle / peak |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Baseline | Closed | B | 10 / 415 / 29 | 10–20 | 3980 / 1304 / 1358 | 3990 | 630 / 1852 / 476 | 280 | 33016 / 44384 |
| Baseline | Closed | D | 1680 / 1144 / 946 | 1500–2130 | 3950 / 1312 / 1479 | 5630 | 600 / 1848 / 525 | 280 | 34184 / 45612 |
| Baseline | Closed | E | 2140 / 1144 / 967 | 1820–2280 | 4540 / 1316 / 1519 | 6580 | 720 / 1856 / 549 | 276 | 35024 / 47536 |
| Candidate | Closed | B | 20 / 397 / 28 | 10–20 | 4070 / 1304 / 1258 | 4090 | 140 / 1860 / 101 | 281 | 32996 / 43884 |
| Candidate | Closed | D | 1470 / 1144 / 531 | 1380–1550 | 4230 / 1312 / 1356 | 5610 | 140 / 1864 / 102 | 279 | 34200 / 45708 |
| Candidate | Closed | E | 1430 / 1148 / 575 | 1290–1580 | 4270 / 1320 / 1374 | 5750 | 180 / 1860 / 97 | 279 | 35004 / 47480 |
| Baseline | Open | B | 10 / 426 / 28 | 10–20 | 4170 / 1304 / 1385 | 4180 | 3000 / 2152 / 1827 | 278 | 33636 / 45396 |
| Baseline | Open | D | 1820 / 1148 / 994 | 1820–1900 | 4350 / 1316 / 1629 | 6170 | 3250 / 2156 / 2227 | 275 | 34788 / 46528 |
| Baseline | Open | E | 2150 / 1148 / 1056 | 1650–2240 | 4320 / 1320 / 1748 | 6470 | 3160 / 2160 / 2233 | 275 | 35652 / 48396 |
| Candidate | Open | B | 10 / 420 / 28 | 10–20 | 4230 / 1308 / 1326 | 4240 | 2660 / 2164 / 484 | 278 | 33656 / 45384 |
| Candidate | Open | D | 1620 / 1148 / 535 | 1380–1670 | 4480 / 1320 / 1477 | 6150 | 2950 / 2168 / 1749 | 276 | 34816 / 46672 |
| Candidate | Open | E | 1570 / 1148 / 572 | 1450–1680 | 4650 / 1316 / 1578 | 6250 | 2770 / 2168 / 1825 | 275 | 35652 / 48564 |

All 36 idle windows used the same observer. The candidate’s public root compressed with gzip at level one measured 7,677,412 / 8,155,423 / 8,559,431 bytes for B / D / E. Relative to B the increases were 478,011 and 882,019 bytes. Controller wait returns, sampled guest memory and compressed size stayed within their respective limits. DNS main-thread switches fell substantially, but the remaining per-second checks still cost CPU.

The unattended runs each exercised 20 trials and confirmations and one deadline rollback per boot. Each pair below gives p50 / p95 in ms over 60 successes for a revision and profile. Open and TXT intervals start at request delivery. Open ends at the first controller read and TXT ends at the verified local answer. HTTPS measures the request separately. Across both revisions all 360 trials were confirmed and all 18 timeout rollbacks restored the expected state.

| Revision | Role set | Trial to open | Trial to TXT | Trial HTTPS | Confirm to open | Confirm to TXT | Confirm HTTPS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Baseline | B | 117.0 / 195.8 | 834.9 / 980.9 | 66.3 / 187.3 | 130.6 / 198.7 | 177.3 / 241.2 | 66.1 / 91.3 |
| Baseline | D | 120.3 / 192.3 | 877.9 / 1035.6 | 65.4 / 160.0 | 89.2 / 196.3 | 146.8 / 228.1 | 68.7 / 95.5 |
| Baseline | E | 106.6 / 181.2 | 1005.7 / 1410.5 | 71.7 / 234.1 | 94.7 / 187.9 | 142.6 / 241.7 | 74.7 / 121.9 |
| Candidate | B | 109.9 / 195.4 | 818.9 / 958.0 | 63.4 / 138.2 | 116.5 / 199.1 | 160.5 / 233.9 | 70.3 / 94.9 |
| Candidate | D | 113.2 / 190.9 | 883.5 / 978.5 | 67.4 / 142.5 | 125.5 / 199.2 | 178.5 / 258.3 | 71.3 / 95.1 |
| Candidate | E | 124.5 / 197.8 | 982.5 / 1080.1 | 67.8 / 167.7 | 102.7 / 193.3 | 144.0 / 262.0 | 61.0 / 90.8 |

In E the baseline trial-to-TXT p95 exceeded the relative limit. The candidate’s trial and confirmation observations met the limits against B. E’s trial HTTPS p95 was 167.7 ms against B’s 138.2 ms, 21.4% higher. Keep that tail visible in the management review. Results exclude boots with detected host build overlap and a failed capture waiting for active settings during concurrent compilation. Repeated boots used the original workload and deadlines. No performance evidence here covers Web Rescue or a physical board.

### Independent client checks

The [client fixture](../tests/service-bench/client.test.mjs) repeated the same profile rotation on separate lab boots. One peer issued each transaction at a time, with 20 clients per boot. Each pair gives p50 / p95 in ms across 60 successes. Invalid replies, duplicate addresses and unexpected upstream counts fail the boot. One interrupted final boot was repeated with the same inputs.

| Revision | Profile | Discover to ACK | Discover to ARP | Request to ACK | Renew | Cold DNS | Warm DNS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Baseline | B | 4.32 / 3056.22 | 4.66 / 3056.8 | 2.82 / 23.44 | 1.08 / 3.1 | 0.84 / 3.92 | 0.34 / 0.91 |
| Baseline | D | 8.64 / 3058.77 | 9.17 / 3060.25 | 5.31 / 17.63 | 1.17 / 4.24 | 2.22 / 7.22 | 0.52 / 1.42 |
| Baseline | E | 129.92 / 174.64 | 130.37 / 175.71 | 15.21 / 40.71 | 9.85 / 20.29 | 2.27 / 12.95 | 0.47 / 1.1 |
| Candidate | B | 4.16 / 3049.66 | 4.48 / 3050.62 | 2.79 / 21.28 | 1.16 / 3.01 | 0.76 / 1.64 | 0.24 / 0.4 |
| Candidate | D | 7.21 / 3059.43 | 7.53 / 3060.23 | 4.49 / 20.47 | 1.32 / 4.05 | 2.3 / 7.15 | 0.51 / 1.49 |
| Candidate | E | 139.66 / 188.01 | 140.17 / 188.5 | 18.16 / 46.49 | 8.82 / 18.25 | 2.43 / 13.43 | 0.48 / 1.05 |

D met the relative transaction limits. In E, acquisition through ACK and ARP was faster at p95 than in B, but the REQUEST-to-ACK stage and renewal were outside the limits on both revisions. Candidate E also missed the matched cold DNS p95 limit of 11.64 ms. Its 13.43 ms is close to the earlier 12.95 ms, while B fell from 3.92 to 1.64 ms. The measurements establish a failed limit but do not establish its cause.

Local and cached cells give the number of successful responses before releasing upstream traffic and the maximum latency in ms across three single-miss and three 40-miss holds. All finished within 500 ms. Burst cells count successful / error / timed-out misses in the three bursts. The two repair cells give the longest observed gap between good probes spanning a miss and the longest interval from exit acknowledgement to success, in ms. Probes were 125 ms apart with a 500 ms deadline. A gap is only observable when a probe misses.

| Revision | Profile | Local | Cached | Burst | DNS gap / recovery | DHCP gap / recovery | Occupied offers |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Baseline | B | 6 / 34.44 | 6 / 34.53 | 120 / 0 / 0 | 2267.24 / 2152.64 | 1009.77 / 837.74 | 0 |
| Baseline | D | 6 / 44.36 | 6 / 44.65 | 96 / 24 / 0 | 2012.26 / 1914.88 | 368.28 / 358.49 | 0 |
| Baseline | E | 6 / 46.5 | 6 / 46.76 | 96 / 24 / 0 | 374.88 / 200.8 | 255.5 / 111.43 | 0 |
| Candidate | B | 6 / 43.98 | 6 / 44.16 | 120 / 0 / 0 | 2011.2 / 1930.2 | 381.52 / 208.35 | 0 |
| Candidate | D | 6 / 53.42 | 6 / 53.7 | 96 / 24 / 0 | 2009.71 / 1924.01 | 502.89 / 397.49 | 0 |
| Candidate | E | 6 / 79.66 | 6 / 80.07 | 96 / 24 / 0 | 2263.75 / 2099.34 | 528.09 / 382.49 | 0 |

Each worker was stopped once per boot and recovered with a new process identity. The affected DNS worker forwarded the first previously cached question again after replacement. DHCP replacement retained the DNS cache. Each candidate burst returned eight explicit errors with 32 upstream slots. A new question succeeded after release. No occupied address was offered in these 18 checks. This small control does not demonstrate conflict detection on an arbitrary LAN. The shared address and lease withdrawal checks use the [separate scope harness](../tests/e2e/host/lan/lan_scope_test.mbt).

### Shared and independent networks

A supplemental run used the scope changes from [the LAN integration](https://github.com/openlepus/openlepus/pull/133) on both sides. Only the three report locations differed between builds, with identical private instrumentation. The router had one emulated vCPU and ran both replacements. One dashboard remained connected while a wired peer and an associated simulated station used a bridge or separate networks. Measure after setup and four seconds of settling. Read the same process IDs and start times, CPU ticks, PSS and main-thread switch counts via the lab console at both ends of each 60-second window. Alternate builds within each pair in shared, separate, separate, shared, shared, separate order. Repeat entire boots after competing host builds.

Each row covers three fresh boots. Process cells use the units above. The last column sums DNS and controller CPU within a boot before taking the median. The shared LAN has a single DNS worker.

| Revision | Scope | LAN DNS | Separate radio DNS | Controller | CPU sum |
| --- | --- | ---: | ---: | ---: | ---: |
| Baseline | Shared | 2120 / 1156 / 1195 | — | 7269 / 2068 / 3130 | 9445 |
| Candidate | Shared | 1658 / 1156 / 630 | — | 6979 / 2064 / 3024 | 8637 |
| Baseline | Separate | 2195 / 680 / 1212 | 599 / 636 / 216 | 7737 / 2092 / 3612 | 10466 |
| Candidate | Separate | 1568 / 680 / 692 | 697 / 636 / 208 | 7752 / 2092 / 3481 | 9963 |

The wired lease reader used fewer voluntary switches in both topologies. The independent radio worker avoids that wired reader and showed no corresponding reduction in CPU. Its median rose by 98 ms/min. Three samples cannot establish the cause. Do not extrapolate the single-LAN budget to a board or claim a gain for each worker.

## Wired recovery across cold boots

The [LAN reboot test](../tests/e2e/host/lan/lan_reboot_test.mbt) starts with a fresh disk and the OpenLepus DHCP and DNS services. It confirms a reservation, obtains a separate lease, takes that client offline and interrupts an unconfirmed pool change. After reboot it checks the confirmed settings, restored lease, service owners, the reserved client's address and both DNS names.

An [earlier comparison](https://github.com/openlepus/openlepus/blob/549fb110283307c819f6f62aea98e9bc02fceaa3/tests/e2e/provider-fallback.test.mjs) changed implementations on an isolated LAN. It released dynamic leases before replacing DHCP. Neither implementation imported the other's bindings. This experiment did not establish live handover. A missing lease table cannot establish that an address is free.

One initial run timed out after 10 s waiting for the returning client's ACK during the DNS-only change. The complete 15-boot sequence passed on a fresh disk with unchanged assertions and no retransmission. An [earlier cold-start run](https://github.com/openlepus/openlepus/actions/runs/49784877282/job/153390617922) also missed an initial OFFER. Neither trace establishes the cause. Keep single-packet delivery across cold starts and clock boundaries open for investigation.

## Web Rescue on the same program revision

The observations below predate the standalone EFI migration. U-Boot sizes refer to that historical firmware and are not current build outputs.

The [pre-boot checks](../tools/run.mbtx) ran U-Boot and the EFI application on isolated ARM64 QEMU links. A separate client acquired its own address. The router ran no Linux services during diagnosis. No host resolver or emulator DHCP server answered on the recovery link.

| Image and media | Verified behavior |
| --- | --- |
| Fixed address and DHCP-only controls | Direct access remained available. DHCP alone supplied a 60 s lease without a gateway or resolver. Filling all four slots left static access usable. Renewal completed during a read-only scan. |
| DHCP and DNS, absent and damaged disk | [Chrome](../tests/e2e/host/rescue/rescue_name_test.mbt) used the client's resolver for `rescue.test` to reach the page and a fresh event in English and Simplified Chinese. No upstream was available. DNS requires DHCP in this profile. |
| Local DNS under load | A stalled TCP pair exhausted both slots. UDP still answered, timed-out slots were reusable and a later TCP query worked. The local record has TTL zero. |
| [Linux → firmware → Linux](../tests/e2e/host/rescue/rescue_lease_recovery_test.mbt) | The content of the Linux disk was unchanged. The firmware used its own volatile pool. Linux rejected the recovery address, excluded a competing client from the saved lease, acknowledged the returning client and restored its reservation. |

The client received an address and resolver in 82 ms without media and 88 ms with damaged media. It made 21 lookups on each boot. The slowest took 28 and 41 ms respectively. A separate read-only scan permitted another seven lookups. Diagnostic maxima across the instrumented DNS runs were 11,618 tracked heap bytes, 15,696 lwIP heap bytes and 19 of 24 TCP control blocks.

### Interrupted installation

A separate local rehearsal used an instrumented provisioned image, an isolated ARM64 client and a disposable 145 MiB disk without a viable OS. Device-specific installation material stays private. The client received its first lease in 84 ms. Power was cut after the second write event. Part of slot A had been written. On the same disk the next boot reported an incomplete installation and provided a new lease in 110 ms.

The client restarted the complete 19,770,848-byte signed upload from the beginning. Progress from the first attempt was lost. During the retry the client observed 19 writing events and 52 lookups, with a maximum lookup time of 42 ms. The new installation booted Linux from slot A. The client obtained a Linux LAN lease and a wired TXT answer. Linux returned NXDOMAIN for the recovery name. The installation began without prior confirmed settings. The reverse-trip check above covers existing Linux settings and state.

### Firmware limits

Adding DNS to the DHCP-only build increased the diagnostic EFI file from 187,392 to 196,608 bytes and U-Boot from 1,704,296 to 1,713,512 bytes. For the provisioned build the EFI file grew from 631,296 to 640,512 bytes and U-Boot from 2,156,976 to 2,166,192 bytes. The respective loaded image deltas were 12,288 and 16,384 bytes. Both fit the 48 KiB file and 64 KiB loaded growth limits.

The instrumented installation reported a 131,072-byte upload window, peaks of 23,218 tracked heap bytes, 7,800 lwIP heap bytes and seven TCP control blocks, with no reported allocation errors. These counters cover the measured firmware paths. Physical NIC behavior, simultaneous clients on real hardware and deployment remain unverified.

## Address check follow-up

The [new allocation check](service-providers.md#checking-a-new-address) changes the first-offer cost. The [same client](../tests/service-bench/client.test.mjs) ran on isolated ARM64 QEMU links with one Cortex-A57 vCPU and 256 MiB per router, in order `BCECEBEBC`. Each profile had three fresh boots with 20 sequential acquisitions and 20 unicast renewals per boot. All 180 of each succeeded. The first three columns of timings give p50 / p95 in milliseconds over 60 samples. The last column gives the range of three separate offer-only observations per profile.

| Profile | DISCOVER to OFFER | DISCOVER through ACK and gateway ARP | Renewal | Occupied candidate to alternative OFFER |
| --- | ---: | ---: | ---: | ---: |
| B · split dnsmasq | 2.5 / 3,023.0 | 8.4 / 3,039.4 | 2.9 / 7.3 | 3,014–3,022 |
| C · candidate DHCP only | 122.1 / 143.0 | 145.0 / 175.6 | 8.6 / 28.8 | 138–147 |
| E · both candidates | 117.9 / 172.0 | 139.4 / 209.5 | 9.5 / 25.9 | 136–150 |

Every static peer answered the reference's ICMP request or the candidate's ARP request. None of the nine boots offered the occupied address. New allocations pay the observation delay. Renewals skip it but still incur scheduling and storage costs. The reference had the fastest median and the slowest p95 acquisition. These measurements do not predict hardware latency. Profile E still returned eight errors in each 40-query DNS miss burst.

In a separate [mixed workload](../tests/e2e/host/lan/dhcp_test.mbt) the first serial implementation lost an eight-second renewal behind 45 new clients. With up to four independent checks, the T1 renewal succeeded in both C and E. The [shared four-slot test](../tests/e2e/host/network/allocation.mbt) also verified exhaustion, a valid renewal and continued static access. These are functional checks, not percentile samples.

**Web Rescue** ran separately on the isolated firmware link. The [DHCP and DNS observer](../tests/service-bench/rescue-offer.test.mjs) saw an ARP request and a different offer after 109 ms. The [DHCP suite](../tests/e2e/host/rescue/rescue_dhcp_test.mbt) took 112 ms through ACK and gateway ARP on the uninstrumented image. A static peer kept its address, a lease renewed after exhaustion and both languages remained reachable over the fixed-address path. The optional DHCP build added 25 KiB each to the EFI file and U-Boot image and 28 KiB to the loaded image relative to fixed-address Rescue. These are individual observations. The firmware still uses a separate, volatile pool.

## Protocol evidence

The [protocol cases](protocols.md) give the section references, packet expectations and updates. These observations cover the selected profiles and inputs. No general conformance claim follows from them. “Reference” means the pinned dnsmasq with this project's options. “Linux” describes the candidate service. UEFI refers to the optional pre-boot image, with no Linux instance on the recovery device.

### DHCPv4

The independent [wire client](../tests/e2e/host/network/exchange.mbt) verifies the transaction, link destination, IP destination, options and ARP reply. The [common cases](../tests/e2e/host/network/allocation.mbt) and [engine tests](../libs/model/service/dhcp/engine_test.mbt) exercise these rules.

| Case and expectation | Linux | UEFI Web Rescue | Reference and boundary |
| --- | --- | --- | --- |
| RFC 2131 §§4.1, 4.3.1–2. Select one server, check delivery and preserve retransmission identity. | OFFER and ACK matched. Foreign selections had no ACK. Broadcast and direct delivery worked. | Same wire cases with four slots. | Reference also completed the basic exchange. Relay agents are outside the direct LAN profile. |
| RFC 2131 §3.2 and §4.3.2. A known returning client can reclaim its lease. Do not invent an unknown binding. | INIT-REBOOT, renew, rebind and reuse after expiry passed. A wrong subnet produced NAK. | Same on the current boot. A restart discards the table. | Non-authoritative dnsmasq stayed silent for an unknown client on the wrong subnet. Linux [cold recovery](../tests/e2e/host/lan/lease_recovery_test.mbt) is a separate test. |
| RFC 4361 §§6.1, 6.3–6.4 and RFC 6842 §3 update client identity and option 61 handling. Use the supplied identity, fall back to the hardware address when absent and echo a supplied identifier. | Type 1, type 255 and legacy clients remained distinct. Echo checked on OFFER, ACK and NAK. | Same cases, including the full identifier. | The pinned reference omitted the echo. The server tests do not certify client identifier generation. |
| RFC 2132 §§3, 9. Return mask before router and advertise only usable services. RFC 3396 §§5–7 update option parsing. Join fragments in options, file, then sname order. | Correct mask, router, resolver and timers. The same identity survived split and unsplit requests. | No gateway. DNS option 6 only with both listeners ready. Split identifier worked. | Reference handled its original fragments but rejected the equivalent unsplit renewal. [Option tests](../libs/model/service/dhcp/options_test.mbt) cover overload and lengths. |
| RFC 2131 §§4.3.3–5. Withhold declined addresses, release a binding and answer INFORM without allocating. | DECLINE quarantine, RELEASE and INFORM passed. An eight-second binding became available after expiry. | Same volatile behavior. | The reference offered a declined address again in the exhausted pool and granted 120 s on an eight-second request. Minimum duration is policy. |
| RFC 2131 §§2.2, 3.1 and 4.3.1 cover candidate address checks. RFC 5227 §2.1 covers the client's independent check. | The original worker offered an occupied address. The [follow-up](#address-check-follow-up) avoided it in C and E. | The [firmware observer](../tests/service-bench/rescue-offer.test.mjs) originally received the occupied address after 4.9 ms. The new server chose another after an ARP reply. | The reference chose another address after an ICMP reply. Observers stopped at OFFER. Silence cannot prove an address is free. |
| RFC 2131 §4.4.5 and RFC 2132 §3.8. Revoke expired WAN state. Use the advertised order by local policy. | [The WAN client](../tests/e2e/host/routing/browser_test.mbt) renewed, withdrew the route and resolver set at expiry and resumed with a new lease. [Changing only the alternate](../apps/network/wan_wbtest.mbt) also [invalidated the old generation](../libs/model/service/dns/alternate_test.mbt). | No WAN client or route. | The native client owns renewal scheduling on Linux. Server tests alone do not measure client timer accuracy. |

### DNS

The [host fixture](../tests/e2e/host/lan/dns_forwarder_test.mbt) controls upstream packets. The [firmware client](../tests/e2e/host/rescue/rescue_dns_test.mbt) and [browser](../tests/e2e/host/rescue/rescue_name_test.mbt) use a separate virtual link. Forwarding, failure caching and failover have no UEFI counterpart.

| Case and expectation | Linux | UEFI Web Rescue | Reference and boundary |
| --- | --- | --- | --- |
| RFC 1034 §4.3.2, RFC 1035 §4.1 and RFC 8020 §3.1. Distinguish missing names, missing types and empty non-terminals. | Tested local TXT and A records, NODATA, NXDOMAIN and no upstream packet for the test zone. | Only the recovery name has an A record. No recursion. A direct request outside the zone was refused. | Reference replied to the local marker. Its results do not establish equivalent negative handling for every type. |
| RFC 9619 §4 updates RFC 1035. Reject multiple questions in a standard QUERY with FORMERR. | Returned FORMERR. Independent A and AAAA requests still worked. | Returned FORMERR. | The [earlier reference capture](protocols.md#observed-differences) returned REFUSED. The comparison fixture accepts either response. |
| RFC 6891 §6. Negotiate a bounded size, reject duplicate OPT and signal unsupported versions. | [Shared parser](../libs/model/service/dns/query_test.mbt) and loopback checks covered the 512-byte floor, local 1,232-byte ceiling, FORMERR and BADVERS. | Bounded UDP input and EDNS replies observed. | Endpoint tests do not cover all EDNS options or a reference parity matrix. |
| RFC 1035 §4.2, RFC 2181 §9 and RFC 7766 update transport expectations. Retry truncation over TCP, accept direct TCP and bound stalled peers. | Upstream TC, downstream truncation, partial frames, timeout, cancellation and rebinding passed. | Two occupied TCP slots, timeout, reuse and concurrent UDP passed. The single record fits even the smallest valid response budget. | Shared [firmware vectors](../libs/model/service/dns/firmware_test.mbt) force truncation. [TCP reachability](../tests/e2e/host/lan/dns_transport_test.mbt) was checked independently with split dnsmasq. |
| RFC 5452 §9.1 matching and RFC 5625 §§3–4 proxy guidance. | [Transport tests](../apps/daemons/dnsd/server/server_wbtest.mbt) rejected replies from a different source port and incorrect IDs. [Alias, opaque record and response flag cases](../libs/model/service/dns/forward_test.mbt) passed. | Local endpoint only. | Guidance includes cases beyond the selected fixture. No DNSSEC validator was tested. |
| RFC 2181 §§5.2, 8 and RFC 2308 §5. Age positive data, expire negative data at the smaller SOA lifetime and distinguish name and type keys. | [Cache tests](../libs/model/service/dns/cache_test.mbt) and [RRset tests](../libs/model/service/dns/rrset_test.mbt) checked TTLs, zero lifetime and lower bounds. NXDOMAIN and NODATA expired and a new query reached the upstream. | TTL zero, no cache. | [Cross-client warm reuse](../tests/service-bench/client.test.mjs) was measured on all five profiles. Internal cache policies differ. |
| RFC 9520 §3 updates RFC 2308 failure caching. Exhaust eligible servers before suppressing matching requests. | [Alternate tests](../libs/model/service/dns/alternate_test.mbt) checked per-transport limits, late replies, backoff and replacement. [Loopback tests](../tests/e2e/host/lan/dns_forwarder_test.mbt) verified suppression followed by recovery. | No upstream. | Local policy backs off from 2 to 30 s. The burst fixture counts client-visible errors separately. The measured revision had no dedicated overload counter. Current [worker counters](service-providers.md#moonbit-dns) distinguish capacity rejections from upstream SERVFAIL. |
| RFC 2132 §3.14 gives an input name. RFC 6761 §6.2 reserves the test suffix. | A [separate reader](../tests/e2e/host/lan/dns_leases_test.mbt) verified mixed case, renaming, collisions, release and reuse with both lease sources. Only the native lease test waited for expiry. The provider's published name determines what can be validated. | Static `rescue.test` only. No lease-derived names. | The reference strips suffixes and keeps one claimant. No `home.arpa` service was enabled. RFC 8375 §§3–4 delegation handling remains outside this experiment. |
