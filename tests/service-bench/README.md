# Wired service comparison

See the [historical measurements and limits](https://github.com/openlepus/openlepus/blob/f3fc16d5bbd56cc69d91f7cd0deee527459f22ff/docs/provider-review.md) for Linux and Web Rescue.

Profile E runs the OpenLepus DHCPv4 server and DNS forwarder together. A is the combined dnsmasq reference. B isolates the cost of splitting dnsmasq. Compare C and D with B to isolate one worker at a time. A through D are lab controls. Each letter in a run order starts a fresh ARM64 Linux guest.

| Profile | `OPENLEPUS_SERVICES` | Wired DHCPv4 | Wired DNS |
| --- | --- | --- | --- |
| A | `combined` | dnsmasq | Same dnsmasq process |
| B | `split` | DHCP-only dnsmasq | DNS-only dnsmasq |
| C | `dhcp` | `lepus-dhcpd` | DNS-only dnsmasq |
| D | `dns` | DHCP-only dnsmasq | `lepus-dnsd` |
| E | `native` | `lepus-dhcpd` | `lepus-dnsd` |

## Prepare the comparison

[Build the guests](../../docs/testing.md#build-the-guests) from the checkout under test. The [lab packager](../../tools/image.mbtx) creates the wired and admin roots, separate test identities and standalone worker archives. Keep the same SDK, QEMU on `PATH`, `OPENLEPUS_BUILD_DIR` and current test identities throughout. Run from the repository root and give each run a fresh result name. Keep local captures private.

Use one Cortex-A57 vCPU under TCG and 256 MiB per Linux guest for the [provider review](https://github.com/openlepus/openlepus/blob/f3fc16d5bbd56cc69d91f7cd0deee527459f22ff/docs/service-providers.md#provider-review-criteria). Run boots serially without simulated radios or a public upstream. Keep browsers and feed subscribers out of the baseline. Measure an [open dashboard](#idle-dns-comparison) separately. Record host load and boot order. Check role accounting and the private Ethernet stream before starting guests.

```sh
moon run tools/e2e.mbtx -- bench
```

## Controller and whole-router measurements

```sh
tests/service-bench/prepare.sh counted
moon run tools/e2e.mbtx -- bench-run counted matrix ABCDECDEABEABCD 60 20 1
tests/service-bench/prepare.sh plain
moon run tools/e2e.mbtx -- bench-run plain control AB 60 20 1
```

The arguments after the result name are boot order, idle seconds, confirmed trials per boot and vCPUs. Defaults are `ABBAAB 60 20 1`. Two vCPUs are available for exploratory controls only. The matrix rotates the starting profile over three rounds. The plain run checks the effect of the loop counter on A and B.

Use a clean checkout and the same observer hash for each comparison. Only `counted` instruments the controller. The [driver](run.mjs) checks process ownership, HTTPS, active settings and rollback on each isolated boot. Keep identities and traces private. Find metadata, per-boot JSON and the summary under `tests/service-bench/_build/<mode>/<name>/`. To regenerate the table from complete captures, run

```sh
moon run tools/e2e.mbtx -- bench-summary tests/service-bench/_build/counted/matrix
```

- **Package size.** Measure the public, unmodified wired root plus the selected worker archives, raw and compressed with `gzip -n -1`. Exclude the counter, observer and test identity. The common root still contains dnsmasq in E. The distinct provider executable total counts each active path once, including the one ELF shared by both B processes.
- **Idle activity.** The CPU interval starts after the first wired health record, a four-second wait, a local TXT check and the initial census. The controller counter starts three seconds after loop creation and runs for the same duration on the Async scheduler clock. Report main-thread voluntary context switches separately. Linux task creation includes threads. A PID and birth time identify each observed provider instance.
- **Memory.** Report MemTotal minus MemAvailable for the guest. Sum PSS once per PID across init, controller, manager, HTTPS and providers. Report the observer separately. Samples can miss brief peaks.
- **Trial timing.** Each trial changes the DHCP pool via HTTPS. Linux inotify delivery approximates inbox publication, first controller open and active-record publication on the guest boot clock. Same-batch opens are unresolved. Trial open to publication includes the 400 ms response drain. Readback checks active values, the running pool and local TXT. HTTPS duration uses a separate host clock.
- **Rollback.** One additional unconfirmed trial checks recovery of the prior durable settings from the original 30-second deadline. Ordinary trial and confirmation samples exclude this final change.

The [summary](summary.mjs) pools observations by profile and metric. Counts show valid observations over total samples. A dash means no usable observation. With one vCPU, at least three boots and at least 20 valid observations, cells show nearest-rank p50 and p95. Otherwise they show the median and maximum. Report failures separately.

### Idle DNS comparison

Prepare `counted` as above and install the [browser dependencies](../../docs/development.md#browser-checks). Use the same observer and driver on both revisions. The probe waits for `/run/observations/wired-health` before sampling.

```sh
moon run tools/e2e.mbtx -- bench-run counted unattended BDEDEBEBD 60 20 1
moon run tools/e2e.mbtx -- bench-run counted dashboard BDEDEBEBD 60 0 1 managed
moon run tools/e2e.mbtx -- bench-clients transactions BDEDEBEBD 20
```

Zero confirmations select an idle window alone, with no trial or rollback. Add `managed` to open the wired dashboard in Chrome without a login. The driver requires a network reading before the first census, additional network frames during the run, one uninterrupted HTTP/2 event stream and a fresh page at the end. It records a frame count without saving the page contents. An idle-only run samples memory at the two endpoints. Keep that maximum separate from peaks sampled during configuration changes.

The per-minute CPU rows normalize the process ticks by the guest clock frequency and measured interval. Compare each DNS worker, its controller, the manager and the HTTPS worker separately. A voluntary switch on the main thread and a completed controller wait measure different events. For the delayed upstream checks, inspect both the local and warm `within500ms` counts in the [client results](#client-transactions-and-repair).

## Client transactions and repair

```sh
moon run tools/e2e.mbtx -- bench-clients client-formal ABCDEBCDEACDEAB 20
```

The [client driver](clients.mjs) takes a result name, boot order and client count per boot. It uses the uninstrumented admin lab root for role-specific stop commands. Two private QEMU Ethernet streams connect the [LAN clients and WAN responder](client-lab.mjs). Keep these measurements separate from the wired controller pass.

- **Routine requests.** Measure DISCOVER to OFFER, DISCOVER to ACK, REQUEST to ACK, DISCOVER through gateway ARP and unicast renewal. For DNS, the first two leased clients alternate cold queries and exchange names for the warm pass. Check the expected IPv4 address and one upstream query per name across both passes.
- **Delayed upstream.** Send one miss, then a burst of 40 misses. In each pass, release held replies about 350 ms after the first miss reaches the upstream. Check local TXT and a cached answer during each hold. Count successful answers, DNS errors, replies later than 2 s and missing replies after a further 500 ms. Client and upstream peaks measure outstanding requests at those endpoints. Internal queue depth is unknown.
- **Repair.** Stop DNS and DHCP in turn. Send TXT queries and renewals every 125 ms with a 500 ms success deadline. Record late and missing replies separately. Measure the time from the first miss and the last good reply to the next success. Also measure from acknowledged exit to the first successful response to a new probe. Check which PIDs changed. Profile A replaces its shared process on either stop.
- **Occupied address.** A static peer uses a pool address outside the lease table. A second client requests it in DISCOVER. Record ARP and ICMP observations and the address offered. Stop at OFFER without requesting or configuring that address. An overlapping offer blocks qualification even when the test completes.

See `tests/service-bench/_build/clients/<name>/` for metadata, per-boot JSON and `summary.json`. The [workload](client.test.mjs) measures host elapsed time in microseconds for routine requests. The driver pools individual samples and emits percentiles only for a complete run with at least three boots per reported profile and 20 clients per boot. Check `measurementComplete` for missing boots and `checks` for delayed controls, the local deadline and occupied offers. A complete measurement can expose a failed check. A null check means the evidence is incomplete. Keep burst and recovery observations separate from routine latency.

### DNS overload and recovery

Run this comparison separately with the browser dependencies and the lab relay image available. Use B for the split reference, D for OpenLepus DNS and E for the OpenLepus pair.

```sh
moon run tools/e2e.mbtx -- bench-clients capacity-native E 2 overload
moon run tools/e2e.mbtx -- bench-clients capacity-formal BDEDEBEBD 20 overload
```

The optional `overload` pass adds a wired dashboard via the isolated relay. Each boot holds one miss, then 32 and 40 distinct misses, followed by 20 more batches of 40. After each of two DNS replacements, it checks the 32-request boundary again. During each hold the client requests local TXT and a cached answer, the browser requests system status and the controller samples provider memory. The reports distinguish management responses received during the hold from responses meeting the two-second deadline.

Expect all 32 boundary answers. For each batch of 40, expect 40 successes on B and 32 successes plus eight SERVFAIL replies on D and E. Check upstream traffic as well as client replies. After the sustained phase, the dashboard should show 168 capacity rejections and zero upstream failures for D and E. Verify the counters reset after each replacement. Inspect the per-boot captures for timing, PSS and repair traces. Missing batches leave the measurement incomplete. A complete run can still report a policy failure.

## Focused checks

The [32-name DNS test](dns.test.mjs) preserves the earlier comparison with two leased clients and one query in flight. It samples LAN provider PSS after leasing and after each cold and warm pass. Keep the individual microsecond samples when alternating providers and pool by cache state.

```sh
for profile in combined split dns native
do
  OPENLEPUS_SERVICES=$profile OPENLEPUS_BOOT_RUNS=3 moon run tools/e2e.mbtx -- bench-dns
done
```

For the independent [Web Rescue offer check](rescue-offer.test.mjs), first build [DNS in Web Rescue](../../docs/testing.md#dns-in-web-rescue) so `rescue-dhcp-dns.bin` is available in the build directory. The static peer resolves `rescue.test` before the competing DISCOVER. Keep this volatile firmware pool separate from Linux results.

```sh
moon run tools/e2e.mbtx -- bench-offer
```

## Compare executable sharing

These profiles use standalone worker executables. To measure the cost of [sharing a service executable](../service-layouts/README.md#real-provider-check), pair C, D and E with `providers`, `providers-dns` and `providers-native`, respectively. Keep the one-vCPU baseline, workload, sampling windows and controller ownership fixed. Verify distinct role PIDs and the shared executable inode. Count the ELF once.

For the supervisor and each worker, compare PSS, resident set size (RSS), wakeups and CPU time. RSS includes shared pages in each process. Use PSS for the combined footprint. Measure wakeups directly and keep voluntary switches separate. This harness counts completed waits only for the wired controller. Check independent service repair, reboot and network trial rollback under each layout. Keep the [six fixture layouts](../service-layouts/README.md#role-matrix) separate from comparisons with real LAN traffic.
