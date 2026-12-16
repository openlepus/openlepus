# Wired service comparison

Compare combined dnsmasq (A) with separate DHCP and DNS workers (B) on one ARM64 Linux router. Each boot uses one Cortex-A57 vCPU under TCG, 256 MiB, a fresh snapshot of the same 24 MiB state disk, an isolated WAN and a loopback-only HTTPS client. No browser or feed subscription runs.

## Run

[Build the guests](../../docs/testing.md#build-the-guests) from the checkout under test. Keep the same SDK, QEMU on PATH, build directory and current test identity for both runs. From the repository root, use a fresh result name for each run.

```sh
tests/service-bench/prepare.sh counted
node tests/service-bench/run.mjs counted comparison ABBAAB
tests/service-bench/prepare.sh plain
node tests/service-bench/run.mjs plain control AB
```

The optional arguments after the name are order, idle seconds, confirmed trials and vCPUs. Defaults are `ABBAAB 60 20 1`. For a short single-profile check, use `node tests/service-bench/run.mjs plain smoke A 3 1`. Keep workload, trial policy and machine limits fixed for comparisons. Use the [review criteria](../../docs/service-providers.md#provider-review-criteria) before drawing conclusions.

The builder copies the current workspace inputs, including uncommitted source, to an ignored temporary directory. It patches the copied [cross build](../../tools/arm64.mbtx) to compile the observer with the pinned musl sysroot. Only the counted copy adds a wired loop counter and replaces the network executable. The plain control uses the original root. Both append the same observer in a separate archive. The real PID 1 and public root assets stay in place. Each invocation reuses its exact guest archive across all boots, varying only `OPENLEPUS_SERVICES`. A role mismatch, failed HTTPS request, unverified setting or missing rollback stops the run.

## DNS forwarding comparison

Use the same built guests to compare the LAN providers with one vCPU, two leased clients, no browser and no simulated radios. The [test](dns.test.mjs) connects two private QEMU Ethernet streams. The WAN peer counts queries and serves a different IPv4 address for each of 32 names. Each client sends half the cold queries, then looks up the names first requested by its peer. Require the right answer and exactly one upstream query per name.

```sh
for profile in combined split dns native; do
  OPENLEPUS_SERVICES=$profile OPENLEPUS_BOOT_RUNS=3 node --test tests/service-bench/dns.test.mjs
done
```

For interleaved comparisons omit `OPENLEPUS_BOOT_RUNS` and rotate the starting profile each round. Pool the individual microsecond samples by profile and cache state. Use nearest-rank percentiles and report the number of boots. Keep host load and query order with the results. Timings span the host client's UDP send through receipt, with one request in flight. The test samples LAN process PSS after leasing and after each query phase. This can miss brief peaks. Use the headless workload separately for whole-router memory and controller wakeups.

## Interpret results

See `tests/service-bench/_build/<mode>/<name>/` for the public root manifest, sizes and SHA-256 hashes in `metadata.json`, one JSON capture per successful boot and `summary.md`. The recorded revision identifies checkout HEAD. Rebuild from clean sources to associate images with a commit. Keep local captures private. The manifest excludes the identity archive and the driver discards the raw serial stream.

- The idle CPU interval starts four seconds after the first wired health record and a TXT probe. The counted interval starts three seconds after loop creation, runs for the same duration on the Async scheduler clock and counts completed waits. Voluntary context switches are a separate metric. Linux task creation includes threads. Provider instances count distinct PID and birth-time pairs seen at sampling points.
- Guest usage is MemTotal minus MemAvailable. Service PSS covers PID 1, controller, manager, nginx and dnsmasq. The observer adds a process, its own image and sampling work in both modes. Its PSS is separate. Maxima sample idle endpoints and transitions. They can miss short peaks. Runtime config sizes cover the firewall file, management listener and dynamic resolver file when present. Lease and durable state files are separate.
- Each trial changes the DHCP pool via HTTPS. Linux inotify delivery times approximate the atomic inbox rename, first controller open and active-record publication. Timestamps use guest boot time. Same-batch opens are unresolved. Open to publication includes the 400 ms response drain. Readback verifies the active values, running pool and local TXT response. HTTPS duration uses a separate host clock.
- One additional unconfirmed trial checks the previous durable settings and measures recovery from the original 30-second deadline. Normal latency samples exclude that trial. The table pools samples per profile and reports nearest-rank p50 and p95 with valid counts. Small samples are exploratory. Use the independent [client](../e2e/service-client.mjs) for actual lease transactions.
