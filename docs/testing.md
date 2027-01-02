# Testing

Use the [pinned SDK](development.md#moonbit-sdk). Isolate guest networks, forward only to loopback and use disposable virtual media. For a physical board, follow the [connected RAM smoke test](bpi-r3-hardware.md#connected-ram-smoke-test). Leave host networking unchanged. Keep the build directory private.

| Question | Where to check |
| --- | --- |
| Does a shared decision work? | [Native and MoonBit JS checks](development.md#workspace-checks), [proofs](development.md#protocol-proofs) and [protocol cases](protocols.md) |
| Does the page recover? | [Chrome checks](development.md#browser-checks) for the dashboard and Rescue |
| Does a client get service with the page closed? | [Wired guest](#standalone-wired-image), [client interoperability](../tests/compatibility/) and [service isolation](#service-isolation) |
| Does a target boot and recover? | [Board emulator](#install-the-bpi-r3-emulator), [firmware](firmware.md) and [physical acceptance](first-release.md) |

The [ARM64 workflow](../.github/workflows/guest.yml) and [suite selection](../.github/ci/guest-plan.sh) define the current regression groups. GitHub Actions runs each selected Linux suite and BPI-R3 profile as a separate matrix job. Keep the virtual and board kernel producers independent so a slow board build cannot block the Linux matrix. Both use [kernel setup](../.github/actions/guest-kernel/action.yml) and share [public programs and pages](../.github/actions/guest-userspace/action.yml) with their consumers.

The [matrix definition](../.github/ci/guest-matrix.jq) expands the selected suites into GitHub Actions jobs. Each row selects named workflow steps after [root filesystem packaging](../.github/ci/guest-root.sh). The base, maintenance and development [EFI profiles](../.github/ci/installed.sh) use independent signed images and can run in parallel. [Direct boot](../.github/ci/guest-boot.sh) shares provisioning and a loader across its profiles. A clean `all` run keeps one serial workspace. Keep [standalone Rescue](../.github/ci/guest-rescue.sh) independent of Linux. The [board checks](../.github/ci/guest-board.sh) accept one phase at a time so the workflow controls the isolated browser lab timeout and peer kernel restore.

Run the affected cases locally for diagnosis. See the [ESP32 guide](../platform/rtos/) for separate C3 QEMU and C2 hardware checks.

## Service isolation

After building the wired guest, run the observer and provider checks on isolated QEMU links.

```sh
moon run tools/build.mbtx -- arm64 observer
OPENLEPUS_SERVICES=native moon run tools/e2e.mbtx -- providers
```

The [provider tests](../tests/e2e/host/lan/providers_test.mbt) assemble a private single-executable image, inspect each process and interrupt one worker at a time. Check the surviving service before waiting for a replacement. Renew the same lease, resolve the local TXT record and check HTTPS again after its worker restarts. An independent ARM64 client checks DNS over TCP. The optional `dhcp` and `dns` profiles keep dnsmasq on the other protocol.

The native suite also boots a disposable `single-lan` image with LAN on `eth0` and WAN on `eth1`. PID 1 supervises Network, Manager, DHCP, DNS, HTTPS and the NTP observer. With a static WAN, renew the lease and resolve its hostname during Network replacement. Check wired HTTPS with an independent TLS client during takeover and once Manager reports readiness after its own restart. Verify the HTTPS privilege drop, interrupt each worker separately, suspend DNS until its watchdog replaces it and check all six direct children are reaped before reboot. DNS must confirm the installed static resolver and original generation on its private channel.

With a DHCP WAN, replace Network while two leased clients query each other's names without retries. Check that both renew the same addresses and only Network changes process identity. Verify the new grant through a changed DNS answer before the previous TTL expires and the source of the next time request. Interrupt the clock and DNS separately. Count temporary forwarding failures during DNS recovery separately from missed local replies during takeover. Device images keep their existing process layout.

For matched idle samples, set `OPENLEPUS_SUPERVISION_SAMPLE=1` on the native provider run. Repeat with `OPENLEPUS_ROUTER_CPUS=1` and `2`. The HTTPS test records host time from VM launch to readiness and first verified access. After five seconds it samples the same seven processes over one guest minute, reporting end PSS in KiB, CPU ticks and main-thread voluntary context switches. With a separate guest kernel built with `CONFIG_SCHEDSTATS=y`, use `OPENLEPUS_SUPERVISION_SAMPLE=schedstats` to enable scheduler accounting and measure wakeups across threads. Missing counters or changed thread identities invalidate the sample. Threads that start and exit between snapshots are invisible.

The [six synthetic layouts](https://github.com/openlepus/openlepus/tree/817f1eac/tests/service-layouts) compared packaging and supervision with counter-only workers. The [A–E measurements](https://github.com/openlepus/openlepus/tree/817f1eac/tests/service-bench) ranked historical builds. Use that revision for their image recipes, timing reports and browser sampling. Current regressions cover [WAN and interrupted trials](../tests/e2e/host/routing/native_profile_test.mbt), [occupied Rescue addresses](../tests/e2e/host/rescue/rescue_dhcp_test.mbt) and [DNS saturation](../tests/e2e/host/lan/dns_forwarder_test.mbt). The DNS fixture holds 1, 32 and 40 requests on loopback and checks rejections, local and cached replies and recovery. It does not measure guest throughput or memory under sustained load.

### Unattended wired sampling

Build the native wired guest and observer from one clean revision in a fresh build directory. The timed guest uses the [single layout](../tests/e2e/host/lan/providers_test.mbt), where Network owns the LAN workers. The separate `single-lan` takeover tests exercise direct PID 1 supervision.

Disable packet capture and set `OPENLEPUS_SOAK_REVISION` to the full commit SHA used for the build and `OPENLEPUS_SOAK_MINUTES` to 1–4320. The runner records the supplied revision. It cannot establish the provenance of reused binaries.

```sh
moon run tools/e2e.mbtx -- endurance
```

For a rehearsal, use the same inputs with `moon run tools/e2e.mbtx -- wired-rehearsal`. The [rehearsal](../tests/e2e/tool-tests/e2e/main.mbt) checks subscription and response handling in JS, recovery and WAN changes in native guests, and reservation rollback through the browser. Only the final fresh guest counts toward the timed interval. Filters are rejected.

The [sampler](../tests/e2e/host/lan/endurance_test.mbt) creates a private `endurance.log` in the build directory and refuses to append to an existing run. Every 15 seconds it samples the guest and renews two leases, checking both DNS answers. Each row includes guest uptime, Linux process count, used memory, observer cost and per-role identity, CPU ticks, PSS and open descriptors. Client timings cover the sampled requests only.

Require a successful exit and a final `complete` record. A changed boot or role identity, an interval over 20 seconds, or a failed client check invalidates the run. Preserve interrupted evidence separately and start again with a new file.

## Guest failure reports

Download the first failed job’s `e2e-*` artifact within three days. For local runs, set `OPENLEPUS_E2E_EVIDENCE` to an absolute directory. The [report](../tests/e2e/host/lab/evidence.mbt) aligns guest, browser and network events on one clock per observed case and includes host CPU, memory and I/O pressure when available. A terminated runner may leave no report.

Actions [mirrors isolated QEMU links](../tests/e2e/host/lab/capture.mbt) by default. Reports retain the last 24 protocol events per link for up to 16 links per case, without raw packets. A quiet link alone cannot establish packet loss. Set the repository variable `OPENLEPUS_E2E_CAPTURE=0` to disable the mirror or export `OPENLEPUS_E2E_CAPTURE=1` to enable it locally. Diagnostics level `off` disables it.

## Run a CI test group locally

Use the same build directory and profile as the corresponding CI job. The [runner](../tools/e2e.mbtx) can preview a guest suite or run host checks directly.

```sh
moon run tools/e2e.mbtx -- --preview installed --test-shard=1/2
moon run tools/e2e.mbtx -- --timeout-ms 30000 guest-plan
```

## Build the guests

The paths below use the [default build directory](development.md#build-directory) `_build/`. If you followed the SDK setup, read `_build/` as `$OPENLEPUS_BUILD_DIR/` and keep that variable set for both builds and tests.

Install `qemu-system-arm`, Clang, LLD, the LLVM tools including `llvm-ar` and `llvm-strip`, GNU Make, binutils, GNU cpio, `libarchive-tools`, `squashfs-tools`, GNU tar, xz, patch, bc, bison, flex, OpenSSL, libelf and OpenSSL development headers, e2fsprogs and a browser test environment. The [host profiles](../tools/setup/ubuntu-host.sh) list the Ubuntu packages for the lab and firmware builds. First builds download source archives and target packages.

```sh
bash tools/setup/install-web.sh
export PATH="$PWD/tests/e2e/node_modules/.bin:$PATH"
moon run tools/build.mbtx -- qemu
JOBS=6 moon run tools/build.mbtx -- kernel
moon run tools/build.mbtx -- arm64 guest
moon run tools/image.mbtx -- lab
```

The default lab and its wired and wireless guests use OpenLepus DHCP and DNS. Leave `OPENLEPUS_SERVICES` unset for native tests.

For comparisons, build with `moon run tools/image.mbtx -- lab --reference` and select `combined`, `split`, `dhcp` or `dns` through `OPENLEPUS_SERVICES`. The alternating wired HTTPS tests and direct lab reference media also need this build. Use a package store that includes [the comparison package](../platform/linux/reference.packages) or unset `OPENLEPUS_ALPINE_STORE` for a fresh download. Only comparison roots add `lab/reference.cpio`. Rebuilding the default lab retires the layer.

If the build container provides a standalone esbuild matching the Web lockfile, keep it on the path. The npm launcher requires Node.js in the same environment.

For [release startup profiling](development.md#choosing-a-build-tool), prepare
`qemu` and `kernel` above before building the board. The virt guest needs
`kernel/out/arch/arm64/boot/Image` built with the current
[virt configuration](../platform/boards/virt/linux.config), including the
virtio SCSI driver, SCSI disk support and SquashFS. If the guest waits for
`/dev/sda`, check that kernel first. Rebuild stale inputs in a fresh directory.
The BPI-R3 kernel under `bpi-r3/kernel` serves a separate target. A successful
profile reports a startup symbol count after manager, HTTPS and routing are ready.

Rebuilding the lab replaces test identities. Stop guests first and rebuild dependent firmware afterward.

Run `moon run tools/run.mbtx -- test` for the dashboard and routing suites with normal trial deadlines. The `--quick` option shortens trials in the verification guest.

## Standalone wired image

Use the [guest build](#build-the-guests) with `device` in place of `lab` for a private SquashFS root. Each build generates a new test identity. Keep `_build/device/` private, including the setup card and the root filesystem with its TLS key. Leave `OPENLEPUS_SERVICES`, `OPENLEPUS_EFI` and `OPENLEPUS_DIRECT_EFI` unset.

```sh
moon run tools/image.mbtx -- device
moon run tools/e2e.mbtx -- embedded-lan
```

The [ARM64 test](../tests/e2e/host/lan/embedded_lan_test.mbt) boots `device/root.sqfs` directly on QEMU `virt` with an empty ext4 disk at `/dev/vda`. The controller starts one DHCPv4 server and one DNS forwarder. A missing worker fails startup. There is no dnsmasq fallback.

An isolated Ethernet client obtains a lease and resolves its local name. A second boot reuses the disk and exposes only local HTTPS over loopback. The browser verifies the matching certificate and checks the saved lease. This test covers direct Linux boot in emulation. Physical port mapping and board storage need separate verification.

## Install the BPI-R3 emulator

The [release manifest](../platform/boards/bpi-r3/qemu.sha256) pins the Linux x86-64 runtime from [OpenLepus Emulator v0.3.0](https://github.com/openlepus/emulator/releases/tag/v0.3.0) and its SHA-256 digest. On Ubuntu 24.04, install curl, GNU tar, gzip, coreutils, `libatomic1`, `libfdt1`, `libglib2.0-0t64`, `libslirp0` and `zlib1g`. The `virt` tests use a separate QEMU installation.

```sh
moon run tools/build.mbtx -- qemu bpi-r3
build_dir=$(moon run tools/build.mbtx -- root)
"$build_dir/bpi-r3/qemu/qemu-system-aarch64" -machine help | grep '^mt7986-router '
```

### Boot from a virtual microSD card

For an installation using release assets, follow the [QEMU guide](qemu.md). To test UEFI, DHCPv4, mDNS and HTTPS on an isolated link, use the [source-based lab](showcase.md).

Install the Linux and browser prerequisites above, `gdisk`, `gzip`, `u-boot-tools` and the device tree compiler with `fdtoverlay`, `fdtget` and `fdtput`. Use a private build directory. Keep `OPENLEPUS_SERVICES`, `OPENLEPUS_EFI` and `OPENLEPUS_DIRECT_EFI` unset.

```sh
moon run tools/build.mbtx -- --jobs 6 kernel bpi-r3
moon run tools/build.mbtx -- --jobs 5 arm64 device
moon run tools/image.mbtx -- device
moon run tools/image.mbtx -- bpi-r3
bash tools/setup/install-web.sh
moon run tools/e2e.mbtx -- board
```

The SD device tree maps switch ports 0–4 to WAN and LAN0–LAN3. The LAN test connects an independent DHCP client on each copper LAN port, checks for distinct leases and resolves client names across ports. It exchanges broadcast and unicast Ethernet frames between LAN0 and each other LAN port and tests upstream forwarding through LAN0. Hardware offload requires separate evidence.

The [offline test](../tests/e2e/host/bpi_r3/dashboard_test.mbt) opens the HTTPS dashboard with WAN disconnected. The [LAN test](../tests/e2e/host/bpi_r3/lan_test.mbt) exercises a separate DHCP client, local lease names, DNS forwarding, NAT, loss of the upstream and cold restart. It compares the observed lease to the dashboard, confirms a DHCP pool change over the live feed and checks that the setting survives another restart. Repeat both image commands together for a fresh identity and empty state. Keep the device directory, virtual disk and setup card private.

This test establishes automatic boot on the emulator. It does not establish boot on a physical board, the physical port order, wireless operation, Web Rescue or eMMC installation. Use the generated image only with the emulator.

## NTP correction

After [building the guests](#build-the-guests), run the isolated clock test with the same pinned SDK and build directory:

```sh
moon run tools/build.mbtx -- arm64 ntp
moon run tools/run.mbtx -- ntp
```

Only the [isolated fixture](../tests/ntp/) adjusts time. The device observes NTP sources.

## DNS in Web Rescue

After [building the guests](#build-the-guests), follow the [firmware setup](firmware.md#reproduce-the-tests) and run `moon run tools/run.mbtx -- probe rescue`. Keep the test NIC on a private stream. The separate DHCP and unicast DNS test variant lets a directly attached client resolve `rescue.test` without an upstream. Check both [UDP and TCP](../tests/e2e/host/rescue/rescue_dns_test.mbt).

## Refactoring tests

Review tests when an owner or boundary changes. Start from the failure a user would notice. Identify the inputs, the independent observation and the layer that can detect the defect.

- Merge cases that exercise the same rule with the same failure semantics. Use data rows for boundary values and keep a name for each failure. Split a long scenario when one failure hides independent checks. Keep a complete sequence when history causes the defect.
- Rewrite checks tied to obsolete helpers, process names or page text against the surviving contract. A published command, an executable's inode, a protocol byte and a platform refusal can themselves be contracts. Keep an independent expected result. Calling the production decision to compute it would hide a shared bug.
- Replay the failing input before and after migration. Delete unit tests for retired features. Skip assertions that only check their absence. Identify the replacement for each assertion about a surviving contract in the review. Keep a small regression case for a discovered defect, even when a proof covers part of it. Preserve useful property generators, fuzz seeds, malformed packets, arithmetic boundaries and sequences of late or repeated events.

For example, test lease expiry at an exact timestamp in the core. Use an independent LAN peer to check actual replies and recovery after restart. Check snapshot delivery and reconnect separately. A missing serial milestone or stale Web view needs its own diagnosis even when the peer succeeds. Keep one integrated recovery path across those layers. Exercise resource selection and fallback on representative messages without repeating the network scenario for each locale.
