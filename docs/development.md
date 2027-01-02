# Development

Use x86-64 Linux with a C compiler, OpenSSL, Git, curl and Bash. All commands start at the repository root. The host demo reads Linux counters and serves its own UI on loopback. No root privileges or changes to host networking are needed.

## Toolchain

### Environment setup

Use the smallest setup for the task. Run the commands below from the repository root.

| Task | Entry point | Scope |
| --- | --- | --- |
| Install the compiler | [install-moonbit.sh](../tools/setup/install-moonbit.sh) | Pinned SDK and Core bundles |
| Bundle pages or test in Chrome | [install-web.sh](../tools/setup/install-web.sh) | Locked esbuild and Playwright packages in `tests/e2e` |
| List Ubuntu host dependencies | [ubuntu-host.sh](../tools/setup/ubuntu-host.sh) | Combine profiles and print a deduplicated list without installing packages |
| Prepare ARM64 inputs | [ubuntu-packages.sh](../tools/setup/ubuntu-packages.sh) and [alpine-packages.sh](../tools/setup/alpine-packages.sh) | Linux sysroot, EFI headers and guest packages |
| Build both CI images | [build-images.sh](../.github/ci/build-images.sh) | Pass pinned image contexts and the LLVM path to Docker BuildKit |

For example, inspect the host packages for a fresh kernel build or an EFI guest job.

```sh
bash tools/setup/ubuntu-host.sh toolchain kernel
bash tools/setup/ubuntu-host.sh guest-efi
```

Update Ubuntu, Alpine and LLVM in [versions.sh](../tools/setup/versions.sh). Update each workflow’s runner label separately when changing the runner OS. Keep SDK checksums with the SDK installer and Web dependency versions in the [npm lockfile](../tests/e2e/package-lock.json).

Add shared package groups to the host list. Select them in the relevant runner or image profile. The [host action](../.github/actions/host-packages/action.yml) owns APT caching. Jobs install the extra kernel group only on a cache miss or a clean build. [MoonBit](../.github/actions/setup-moonbit/action.yml) and [Web setup](../.github/actions/setup-web/action.yml) run independently.

### MoonBit SDK

Use the stable-channel SDK pinned by [CI](../.github/actions/setup-moonbit/action.yml). Moon CLI `0.1.20261218` ships with `moonc` and Core `1.0.0-rc3+59b6157b9`. The host, ARM64 Linux and firmware builds use MoonBit Native to generate C. The dashboard, diagnostics and recovery pages use MoonBit JS.

#### Select the SDK in each shell

Start a fresh Bash shell at the repository root. These settings keep the SDK and [build output](#build-directory) separate from other projects and earlier builds. Close the shell to return to your usual environment.

```sh
export MOON_HOME="$PWD/.local/moonbit-20261218-native"
export PATH="$MOON_HOME/bin:$PATH"
export OPENLEPUS_BUILD_DIR="$PWD/.local/build-20261218-native"
unset MOON_TOOLCHAIN_ROOT MOONC_OVERRIDE
```

#### Install once on x86-64 Linux

Skip this step if the pinned SDK and core are already installed in `$MOON_HOME`. The commands stop if the directory exists or either archive fails its SHA-256 check.

```sh
bash tools/setup/install-moonbit.sh "$MOON_HOME"
```

#### Verify the compiler

Run `moon update` once after installation to refresh the package registry.

```sh
moon version --all
grep '^version' "$MOON_HOME/lib/core/moon.mod"
moon build apps/manager --target-dir "$OPENLEPUS_BUILD_DIR"
```

Verify the compiler and Core versions above and look for `openlepus/manager` with target `native`. The [ARM64 driver](../tools/arm64/driver.mbtx) uses Clang and LLD for static musl binaries. Only the production service C file gets `-Os`. PID 1 and the runtime keep `-O2`. The [firmware build](../tools/firmware.mbtx) uses `-Oz` for generated C and extracts the heap-free loader entry from Clang bitcode.

### LLVM 21

Use Clang, LLD and LLVM 21 for ARM64 Linux, BPI-R3 and firmware. Keep `clang`, `llvm-extract` and `llc` on the same major version for the EFI loader. The host demo only needs a C compiler.

The [CI runners](../.github/ci/host-packages.sh) and [build image](../.github/ci/Dockerfile) use Ubuntu 26.04’s default LLVM major version. They install versioned packages from Ubuntu’s own repositories. The [sysroot recipe](../tools/setup/ubuntu-packages.sh) also uses Ubuntu’s `libclang-rt-21-dev:arm64`.

With the versioned packages `clang-21`, `lld-21` and `llvm-21` installed, select them in the build shell.

```bash
source tools/setup/versions.sh
export PATH="$LLVM_BIN:$PATH"
```

Use a fresh build directory and regenerate any custom `OPENLEPUS_ARM64_SYSROOT` and startup profile when changing toolchains.

## Read-only demo

After [selecting the pinned SDK](#moonbit-sdk), install the pinned esbuild with Node.js 22 or newer and npm. All builds that render browser assets need esbuild on PATH. Firmware also needs gzip to fit each minified script into a single response.

```sh
bash tools/setup/install-web.sh
export PATH="$PWD/tests/e2e/node_modules/.bin:$PATH"
moon run tools/run.mbtx -- demo
```

Open the printed loopback URL. Stop the read-only demo with Ctrl+C.

## Build directory

OpenLepus uses MoonBit's default `_build/` when `OPENLEPUS_BUILD_DIR` is unset or empty. To keep a separate build, export an absolute path or a path relative to the repository root. Use a private, ignored directory such as `.local/preview`. Lab credentials, signing keys and persistent virtual disks also live here. Check what you need to keep before cleaning it.

## Choosing a build tool

For a host task with several steps, use a standalone `.mbtx` script and [Moonsh 0.4.0](https://github.com/openlepus/moonsh/releases/tag/v0.4.0). The first run needs registry access to fetch missing packages. Run commands at the repository root. Pass each operation after `--`.

| Task | Script | Operations |
| --- | --- | --- |
| Prepare dependencies and build ARM64 programs | [build.mbtx](../tools/build.mbtx) | `root`, `fetch`, `qemu`, `qemu bpi-r3`, `kernel`, `kernel bpi-r3`, `arm64`, `arm64 device`, `arm64 observer`, `arm64 probe`, `arm64 ntp`, `board-check` |
| Build and test firmware | [firmware.mbtx](../tools/firmware.mbtx) | `loader`, `rescue`, `http`, `dns` |
| Package releases, guests and updates | [image.mbtx](../tools/image.mbtx) | `release`, `device`, `bpi-r3`, `lab`, `factory`, `update`, `identity`, `provision`, `sign` |
| Run guests and tests | [run.mbtx](../tools/run.mbtx) | `demo`, `guest`, `wired`, `test`, `probe`, [`ntp`](testing.md#ntp-correction), [`coverage`](#moonbit-coverage) |
| Select a test suite | [e2e.mbtx](../tools/e2e.mbtx) | Use `--help` to see usage or `--preview` before a suite to inspect its commands. |
| Rehearse first use and recovery | [showcase.mbtx](../tools/showcase.mbtx) | Follow the [QEMU walkthrough](showcase.md) with a private build directory. |

Use the top-level commands for routine work. Helpers are grouped by task.

- [setup](../tools/setup/) contains the [environment recipes](#environment-setup) shared by local builds and CI.
- [arm64](../tools/arm64/) installs the cross-compiler driver, packs SquashFS and reports device size. Use [size.mbtx](../tools/arm64/size.mbtx) with `--tf-local` for a TF-local build. Add `--compare REPORT` to compare with a saved report for the same profile.
- [check](../tools/check/) generates and verifies the [command registry](../tools/check/command-registry.mbtx), checks the [native boundary](../tools/check/native-boundary.mbtx) and runs [proofs](../tools/check/prove.mbtx).

Local ARM64 device and guest builds group the production ELF by service.
For a release, [prepare the virt kernel and QEMU](testing.md#build-the-guests) from the same revision. Run
`moon run tools/image.mbtx -- release --tf-local --version test-1` to
compile, sample an isolated wired boot and relink before packaging. Use
`--hardware` instead of the TF options for a provisioned board. Keep
`startup.profile` beside the release records. To repeat the layout, pass
`--profile FILE` immediately after `release` with the same build inputs.
A fresh sample can vary with scheduling. Replay checks the object and
initial stripped ELF and skips QEMU. Provisioning still creates fresh keys.

## Workspace checks

Run these checks with the selected SDK. Inspect changes to generated `pkg.generated.mbti` interfaces on both targets.

```sh
moon fmt --check
build_dir=$(moon run tools/build.mbtx -- root)
moon check --target native,js --deny-warn --target-dir "$build_dir"
OPENLEPUS_BUILD_DIR="$build_dir" moon run tools/e2e.mbtx -- model-imports
moon run tools/run.mbtx -- coverage
```

### MoonBit coverage

Open `coverage/index.html` under the [build directory](#build-directory) for workspace branch coverage across Native and MoonBit JS. Keep the source report private. The README badge shows line coverage on main. Chrome, firmware and guest runs are separate.

### Protocol proofs

The required **dashboard** job runs Z3 4.13.3 on every pull request. Pushes to
`main` also run cvc5 1.3.1 in that job. Repeat either check from the repository
root with the [pinned SDK](#moonbit-sdk), `curl`, `sha256sum` and `unzip`.
Both archives target x86-64 Linux. The Z3 build targets glibc 2.35.

```sh
moon run tools/check/prove.mbtx --target native --deny-warn -- z3
moon run tools/check/prove.mbtx --target native --deny-warn -- cvc5
```

### Verification inventory

Use [design for verification](../AGENTS.md#verification) when a transition changes. Prove the production function. State which inputs the caller validates, where that check lives and which effects remain trusted. If a smaller model is necessary, map its states, events and actions to production and show that the mapping preserves each step. Record any missing correspondence. Avoid unproved axioms, preconditions that exclude reachable failures and postconditions that admit an incorrect result.

Update the affected row with the change. Distinguish individual decision contracts from proofs of initialization and preservation over a sequence. Include new proofs in the [required CI job](../.github/workflows/ci.yml), extending its module list if necessary. Keep the [reference cases](protocols.md) and [independent tests](testing.md#refactoring-tests) for the remaining obligations.

| Owner and production source | What the current contracts establish | What remains to verify |
| --- | --- | --- |
| DHCPv4 [lease engine](../libs/model/service/dhcp/engine.mbt) and [store](../libs/model/service/dhcp/store.mbt) | [Production rules](../libs/model/service/dhcp/rules/) cover reply size, ARP timing, expiry guards, renewal, retries and stale work. [Table functions](../libs/model/service/dhcp/internal/table/) prove bounded growth, search, insertion, editing, compaction and restore admission. [Transition proofs](dhcp-verification.md#client-invariant) cover two-address client uniqueness, grant authority and retirement under explicit caller assumptions. | Check [storage and dispatch](dhcp-verification.md). See [rollover and record spacing regressions](dhcp-verification.md#counterexamples). Keep [restart tests](../tests/e2e/host/lan/lease_recovery_test.mbt). |
| DHCPv4 [Linux owner](../apps/daemons/internal/dhcp_worker/worker.mbt) | [Checkpoint and recovery](dhcp-verification.md#publication-and-recovery) cover effect ordering, cancellation, last packet checks and deadline arithmetic. | Check actual completion identity, durable I/O, scope tags and restart with [independent clients](../tests/e2e/host/lan/lease_recovery_test.mbt). [Rescue](../apps/rescue/server/dhcp.mbt) is volatile. |
| DHCPv4 [client](../libs/model/service/dhcp/client_state.mbt) | [Acquisition](../libs/model/service/dhcp/rules/acquisition.mbt) expires at 60,000 elapsed ms. For millisecond offsets, [finite grant admission](../libs/model/service/dhcp/rules/expiry.mbt) requires strictly ordered renewal, rebinding and expiry after transmission, without overflow. The ACK must arrive at or after transmission and before expiry. A finite lease expires at equality. An absent deadline never expires. | Test [stale replies and retransmission](../libs/model/service/dhcp/client_state_test.mbt), [option conversion and infinite grants](../libs/model/service/dhcp/client_lease_test.mbt), transport replacement and [real packet delivery](../tests/e2e/host/lan/dhcpclient_test.mbt). |
| [mDNS multicast replies](../libs/model/service/dns/rules/mdns.mbt) | For a monotonic elapsed interval, the multicast response threshold is 250 ms for competing probes and 1,000 ms otherwise. | The caller identifies probes and owns the clock. Test packet validation, probing, conflicts, known answers and independent clients separately. |
| DNS [framing](../libs/model/service/dns/rules/length.mbt) and [forwarding](../libs/model/service/dns/rules/forward.mbt) | Check frame bounds, decoded response correlation, clock headroom, expiry before decoding and whole-second TTL aging. A positive wait requires an active attempt in the current generation, a nonregressing clock and at most 30,000 ms left. [Count invariants](../libs/model/service/dns/rules/forward.mbtp) cover empty tables, admission, removal, eviction and slot reuse. | The [forwarder](../libs/model/service/dns/forward.mbt) supplies generation, object membership and actual array counts. Test [framing](../libs/model/service/dns/tcp_test.mbt), [replacement and concurrent IDs](../libs/model/service/dns/forward_test.mbt), [wire TTLs](../libs/model/service/dns/cache_test.mbt) and [connected peers](../tests/e2e/host/lan/dns_forwarder_test.mbt). |
| [Compact installation](../libs/model/rescue/compact.mbt) | For 512-byte sectors on the verified Compact layout, each accepted span lies wholly in the requested record or payload. Only verified pending or confirmed systems can leave Rescue when recovery is not requested. | Verify layout identification, record decoding, persistent transitions, payload integrity and actual handoff separately. |
| [New Compact A/B media](../libs/model/rescue/compact.mbt) | Given a verified fresh or active baseline and independent trial validation, only the inactive slot can be staged for repair. Proves slot-specific sector bounds, explicit Rescue priority and fallback after an attempted trial. | Assumes correct layout, baseline and candidate decoding. Prove durable record transitions separately. Check unsigned payload integrity, actual writes, interruption and handoff separately. The [factory guest](../tools/showcase.mbtx) exercises trial consumption, rollback and confirmation. Physical qualification remains separate. |
| Rescue [upload admission](../libs/model/rescue/admission.mbt) | The decoded length fits exactly when it is between 1,792 and 50,331,648 bytes inclusive. | Check [decimal input and refusal order](../libs/model/rescue/admission_test.mbt), [confirmation and buffer ownership](../apps/rescue/server/route.mbt) and [release on disconnect](../apps/rescue/server/main.mbt). |
| Rescue [archive placement](../libs/model/rescue/bundle.mbt) | For kernels of 1 byte through 16 MiB, the archive begins at the first sector after the kernel, in sectors 2 through 32,769 relative to the slot. | [Header tests](../libs/model/rescue/bundle_test.mbt) cover alignment and the installation marker. Firmware owns media reads and payload verification. |
| Rescue [write plans](../libs/model/rescue/write.mbt) and [block sizing](../libs/model/rescue/stream.mbt) | For staged and streamed installs and repairs, the first remaining write and each successful step follow a [unique descending order](../libs/model/rescue/write.mbtp). Failure stops the plan. Only activation or a trial tag completes it. Within a bounded image each block advances without overshoot until exactly the end. | [Staged](../apps/rescue/installer/install.mbt) and [streaming](../apps/rescue/installer/stream.mbt) callers fix the mode and target. A stream must finish the receipt (install only), payload and readback before entering the plan. Trust the mapping to sectors and the [adapter's](../platform/efi/rescue/install.c) flush and readback results. Check [staged write failures](../tests/e2e/host/firmware/media_retry_test.mbt) and [stream interruption and retry](../tests/e2e/browser/routing/rescue.mbt) on disposable disks. Linux shares the block bound but has its own [publication gate](../services/firmware/update.mbt) and [disk checks](../services/firmware/disk.mbt). |
| Rescue [upload completion](../libs/model/rescue/transfer.mbt) | Only code zero reports installation or repair success for the requested operation. Code 2 rejects the package, 3 and 4 indicate the wrong disk, and all other codes report failure. | Check [response bytes and observed stages](../libs/model/rescue/events_test.mbt), [verification before activation](../apps/rescue/installer/stream.mbt) and [interruption and retry on disposable media](../tests/e2e/host/firmware/). |
| HTTP [admission](../libs/model/service/http/admission.mbt) and [TLS input](../libs/model/service/http/tls.mbt) | Decoded body limits and the remaining ciphertext budget for one read. | Check [parsing](../apps/daemons/httpd/protocol/exchange_test.mbt), including invalid lengths, and [transport behavior](../apps/daemons/httpd/transport/server_test.mbt). |
| HTTP/2 [request completion](../libs/model/service/http/stream.mbt) and [reservations](../libs/model/service/http/limits.mbt) | Refusal survives subsequent end events. Before end, uploads alone can advance and must withhold the final byte. Completion requires the declared length with no bytes pending. From empty, admission and release preserve per-connection and worker bounds for calls (16/32) and observers (10/20) separately. | The [adapter](../apps/daemons/httpd/proxy/stream.mbt) owns decoded counts, in-flight writes, unique stream IDs and one release per live reservation. Other connections hold disjoint slots. Check these assumptions, nested observation counts and scheduling through [cancellation and saturation](../apps/daemons/httpd/proxy/http2_wbtest.mbt), [deadlines](../apps/daemons/httpd/protocol/http2_wbtest.mbt) and [wire tests](../tests/e2e/host/lan/wired_https_test.mbt). |
| Rescue [polling](../libs/model/rescue/timing.mbt) | The shared decision gives expiry priority over readiness. Separate contracts check how HTTP requests, events and DNS map their own deadlines and signals to each outcome. A partial DNS frame keeps its deadline even behind a complete query or an unacknowledged reply. | Test [clock wraparound and simultaneous events](../libs/model/rescue/timing_test.mbt), [buffer ownership](../platform/efi/rescue/dns.c) and [firmware delivery](../tests/e2e/host/rescue/rescue_test.mbt). |
| Configuration [trial](../libs/model/service/trial.mbt) | [Admission and opening](../libs/model/service/trial.mbtp) preserve the rollback value and prevent a second admitted trial. An incomplete effect retains the original deadline and saved value. Expiry beats confirmation even when retrying at equality. A completed restore selects the saved value and a completed save selects the candidate. After replacement, sync retries never ask for confirmation. A surviving backup takes precedence on restart. | The [owner](../apps/network/persistence.mbt) supplies the time after readiness, the actual storage outcome and the settlement value. Test [stale IDs](../services/router/requests_wbtest.mbt), [late readiness and interrupted saves](../apps/network/store_wbtest.mbt) and [restart recovery](../tests/e2e/browser/routing/interrupted.mbt). The proof assumes accurate file presence and excludes flush durability. |
| Supervisor [restart slot](../libs/model/service/restart.mbt) | [Transitions](../libs/model/service/restart.mbtp) start empty. Admission requires a free slot, valid request, matching owner and nonzero current epoch on an available target. Other outcomes preserve the slot. Running retries cannot start work. Only a matching completion can finish once. One result survives until the next admission or owner replacement. | Trust the serialized caller, identity comparisons, syntax checks, target selection, peer authentication and fresh owner and operation IDs. Exercise [replacement and cancellation](../libs/model/service/restart_test.mbt) and [independent LAN clients](../tests/e2e/host/services/service_restart_test.mbt). |
| Supervisor [child](../libs/model/service/child.mbt) and controller [progress](../libs/model/service/progress.mbt) | [Per-slot induction](../libs/model/service/child.mbtp) covers initialization, spawn, reap, stop and escalation. Only a waiting slot can launch. A live PID survives until a matching reap. Backoff stays within 2–8 s. A current checkpoint needs a matching owner and age in [0, 10) s. | Supply nonnegative monotonic milliseconds with 8 s of headroom for retries. Test [launch and signals](../apps/init/launch_wbtest.mbt), [session retirement](../apps/init/worker_wbtest.mbt) and [PID plus start time](../services/router/progress_wbtest.mbt). The kernel supplies child identity and exit status. Slot assignment, clock sampling and eventual scheduling remain adapter obligations. |
| [Subscription decisions](../libs/model/service/subscription.mbt) | The receiver rejects gaps, repeats and wraparound. Only a snapshot can start a connection, restore a lost baseline or regain controller authority. The producer and consumer agree given the same baseline and recovery flags. A missing or stale controller is read-only even when storage permits a retry. | [Feed](../services/feed/subscription.mbt) and [client](../apps/dashboard/subscription/client.mbt) supply the baseline, recovery flag and session identity. Check [selection-only retries](../apps/dashboard/subscription/client_wbtest.mbt), [stream framing](../apps/dashboard/subscription/events.mbt), topic coverage, [command restrictions](../libs/model/ui/actions.mbt) and [browser behavior](../tests/e2e/browser/ui/interface_test.mbt). The producer still increments UInt64 revisions. Assume timer and session IDs are distinct while old callbacks can arrive. |
| [Plug isolation](../libs/model/plug/policy.mbt) | Exact UDP and forwarding permissions over all profile, guest, link and service inputs. Boot selection and link identity are trusted. | [Guest peer](../tests/esp32/peer.c) checks wrong-link traffic and lease loss. UDP 5353 is restricted to the physical STA or setup interface matching the profile. In the guarded APSTA trial only STA publishes mDNS and only the AP serves DHCP and local DNS. The proof excludes lwIP forwarding, packet filters and translation. The station source subnet check has separate unit tests. Radio binding and mDNS delivery are tested separately on the C2. |
| [Plug meter](../libs/model/plug/meter.mbt) | The load gate accepts only an enabled output and a magnitude above 596 raw counts. | Calibration and relay observations are inputs. Frame decoding, transitions, stale samples and integration are tested separately. No proof of measurement accuracy. |
| [Plug trial](../libs/model/plug/trial.mbt) | Startup requires verified images and either a matching receipt or armed recovery. The confirmation fixture can commit only before 300 seconds. The persistent saved hotspot uses a separate verified state (4). Its boot and recovery selection are tested in the guest. Acknowledgment requires verified selection and persistence. | [Virtual NOR tests](../tests/esp32/trial.mbtx) exercise reset, connectivity loss, damaged images and interrupted writes. Proofs trust flash observations, timer delivery, token checks and SDK results. The power gate requires an armed trial or verified persistent state, a current boot token and a direct on or off command. The C3 power fixture checks explicit confirmation and stale command rejection. The token does not identify a user. The proof excludes GPIO wiring, electrical behavior and credential handling. |
| [IPv4 and UDP](../libs/model/packet/ipv4.mbt) | The packet helper has no solver contract. The receive paths enforce header bounds before taking views. | Check [odd lengths, overflow, fragmentation and independent checksums](../libs/model/packet/ipv4_test.mbt) and [VLAN rules](../libs/model/switching/vlan_test.mbt). |
| [DNS snapshot](../services/router/snapshot.mbt) | The asynchronous read order, ownership checks and cancellation remain outside the proof. | [Replay](../services/router/dns_wbtest.mbt) a failed save, controller loss, rollback and a reused worker PID. Verify network behavior before and after reconnect with [LAN clients](../tests/e2e/host/bpi_r3/lan_test.mbt). |
| DNS watchdog [timing](../libs/model/service/progress.mbt) | For ordered, nonnegative monotonic samples, a timeout is timely at 500–1000 ms and successive observations are spaced correctly at 2000–32000 ms, inclusive. Both checks reject invalid timestamps. | [Adapter tests](../apps/network/dns_probe_wbtest.mbt) cover clock selection, child identity, cancellation and queue growth. Verify actual stalls and recovery with [guest clients](../tests/e2e/host/lan/providers_test.mbt). |
| Service [probe](../libs/model/service/probe/probe.mbt) | The delayed reply is due for elapsed values in `[200, 2³¹)` ms. | Check [wrapping subtraction](../libs/model/service/probe/probe_test.mbt) and [client exchanges](../tests/e2e/host/services/service_probe_test.mbt). |

## Browser checks

Install Node.js 22 or newer, npm and the stable Chrome channel, then run the commands below after building the manager and dashboard. The browser dependency is pinned in the [lockfile](../tests/e2e/package-lock.json). The tests start and stop their own services on loopback.

Use [Playwright](../tests/e2e/browser/moon.mod) for browser operations such as viewport and navigation measurements. When an assertion needs several DOM values from one instant, register a named function in a [MoonBit probe](../tests/e2e/browser/routing/probe/observations.mbt). Build the probe before the scenario, install it before navigation and pass data through `call_probe` or `wait_for_probe`. Keep inline JavaScript out of the tests.

```sh
bash tools/setup/install-web.sh
build_dir=$(moon run tools/build.mbtx -- root)
export PATH="$PWD/tests/e2e/node_modules/.bin:$PATH"
moon build apps/dashboard apps/dashboard/diagnostics apps/dashboard/recovery --target js --release --target-dir "$build_dir"
moon run apps/manager/build_pages --target-dir "$build_dir"
moon run tools/e2e.mbtx -- rescue-subscription
moon run tools/e2e.mbtx -- tools
moon run tools/e2e.mbtx -- dashboard
moon run tools/e2e.mbtx -- interface
```

## Local feedback and GitHub Actions

Start with formatting, checks and tests for the affected packages. Inspect generated interfaces and exercise the changed behavior. Push a reviewable revision and use the hosted runs for integration and regression results. Continue reviewing the diff while they run. Reproduce failures locally or add a focused check when the hosted suites miss an acceptance criterion.

| Run | Coverage |
| --- | --- |
| [CI](../.github/workflows/ci.yml) on pull requests, merge groups and `main` | Formatting, generated interfaces, Native and MoonBit JS tests and builds, [MoonBit coverage](#moonbit-coverage), tools, Chrome dashboard recovery and interface regressions |
| [ARM64 system](../.github/workflows/guest.yml) on code pull requests and merge groups | Boot the native device and check LAN recovery. Add suites for affected targets. |
| ARM64 system on every push to `main` | Complete device regression with 30-second trials, both EFI loaders, BPI-R3, Rescue and isolated lab fault tests |

The [rules for main](https://github.com/openlepus/openlepus/rules/29601417) require **dashboard** and **PR checks**. CI compares a PR test merge with its first parent. For a merge group it compares the group head with the event’s base SHA so ARM64 selection includes earlier queued changes. Both required checks run again on the group. PR and merge group changes confined to Markdown and `docs/` skip the system tests. Every push to `main` runs the full ARM64 suite because [release verification](../.github/release/publish.sh) requires a successful push run for the exact candidate commit. **PR checks** verifies that selection succeeded and that the dashboard and every selected workflow passed. An unexpected skip, cancellation or failure blocks merging.

The [guest plan](../.github/ci/guest-plan.sh) selects suites for each change. Keep the [selection tests](../tests/e2e/host/guest/plan_test.mbt) aligned with it.

The [userspace cache](../.github/ci/userspace-inputs.sh) separates programs from Web assets. The [ARM64 input cache](../.github/actions/arm64-inputs/action.yml) shares verified Ubuntu sysroot files, EFI headers and Alpine packages. Guest identities and disks stay local.

### Build and browser images

The [CI image workflow](../.github/workflows/ci-image.yml) runs the dashboard and ARM64 checks in parallel. Each job compiles and packages in `openlepus-ci:build`, then mounts the same job-local workspace in `openlepus-ci:browser` for Chrome tests. The [build image](../.github/ci/Dockerfile) includes the standalone esbuild binary, LLVM, the ARM64 sysroot and QEMU. Only the browser image includes Chrome, Node.js and Playwright. The ARM64 browser tests also use QEMU to boot the generated device, EFI and BPI-R3 media.

The [image builder](../.github/ci/build-images.sh) stages only public inputs. CI saves both tagged images together so their shared layers appear once. The exact cache key includes the runner architecture, the recipe and dependency files, and the UTC week. A run on `main` populates the default branch cache when those inputs change. A cache miss builds both images, and a verification job can rebuild after eviction. Source checkouts, credentials and generated guest media stay outside the archive.

Use the builder to pass the pinned versions. Run the image checks in a disposable checkout because the containers write build outputs there.

```sh
bash .github/ci/build-images.sh check
bash .github/ci/build-images.sh
bash .github/ci/run-images.sh image-check
```

Use `system-image-check` for the ARM64 suite. Both suites use the [same two stages](../.github/ci/run-images.sh).

### Following checks

Review [Actions](https://github.com/openlepus/openlepus/actions) for the latest revision. Search for `e2e-ms` to compare fixture, routing and browser timings. Routing tests reuse the probe with separate browser sessions. Some tests overlap, so use job start and end times for runner totals.

Investigate failures before retrying. Check the [failure report](testing.md#guest-failure-reports) from the first attempt before reproducing the case locally. After merge, match the workflows to the merged revision.
