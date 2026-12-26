# Development

Use x86-64 Linux with a C compiler, OpenSSL, Git, curl and Bash. All commands start at the repository root. The host demo reads Linux counters and serves its own UI on loopback. No root privileges or changes to host networking are needed.

## Toolchain

### MoonBit nightly

**OpenLepus requires a pinned MoonBit nightly for native builds.** The host manager, ARM64 Linux services and EFI firmware use the experimental [LLVM backend](https://www.moonbitlang.com/blog/llvm-backend). The dashboard stays on Wasm-GC. The standard RC2 compiler `ca74ebe6d` passes `moon check apps/manager --target llvm` but fails during code generation with `LLVM backend is disabled`.

Match the [CI toolchain](../.github/actions/setup-moonbit/action.yml) when setting up a checkout or switching from the C backend. Use MoonBit CLI `0.1.20261223` with **both** `moonc` and `moonbitlang/core` at `1.0.0-rc3+db98f2bb1-nightly`. The [ARM64 build](../tools/build.mbtx) checks the exact core version before applying its static linking changes to a temporary copy.

#### Select the SDK in each shell

Start a fresh Bash shell at the repository root. These settings keep the SDK and [build output](#build-directory) separate from other projects and earlier builds. Close the shell to return to your usual environment.

```sh
export MOON_HOME="$PWD/.local/moonbit-20261223-nightly"
export PATH="$MOON_HOME/bin:$PATH"
export OPENLEPUS_BUILD_DIR="$PWD/.local/build-20261223-nightly"
export MOON_TOOLCHAIN_ROOT="$PWD/.local/llvm-20261223-nightly"
```

#### Install once on x86-64 Linux

Skip this step if the pinned SDK and core are already installed in `$MOON_HOME`. The commands stop if the directory exists or either archive fails its SHA-256 check.

```sh
bash tools/install-moonbit.sh "$MOON_HOME"
```

#### Prepare the project core once

Run this step even if you already installed the pinned SDK. The pinned core exposes its Linux file descriptor adapter to the native backend only. The [setup script](../tools/prepare-llvm.sh) enables LLVM in the package metadata and bundles a private copy for this checkout. The installed SDK stays unchanged. Use a fresh destination when rebuilding the copy.

```sh
bash tools/prepare-llvm.sh "$MOON_TOOLCHAIN_ROOT"
```

#### CI container

The [CI image](../.github/ci/Dockerfile) installs the same pinned SDK and private LLVM core as the runner setup action. The compile target uses Ubuntu 26.04 LTS packages. The browser target adds Ubuntu's Node.js and npm packages and Chrome from its apt repository. The [image workflow](../.github/workflows/ci-image.yml) verifies the compile and browser environment before building the system target. It reuses Docker build layers across runs.

Run `docker build --file .github/ci/Dockerfile --target browser --tag openlepus-ci:browser .` from the checkout. Use a disposable copy of the sources when running `.github/ci/image-check.sh` inside the container, because test builds write into the checkout.

The system target preloads the Ubuntu ARM64 sysroot, GNU-EFI headers and Alpine guest packages. The Ubuntu packager uses separate signed amd64 archive and ARM64 ports sources. On a Linux host, the same packagers can run apt and apk in their native distribution containers. The build scripts select the exact files to copy into each OpenLepus image. The system image check runs a production archive audit, an ARM64 LAN case, an EFI recovery case and the BPI-R3 board suite.

### Emulator baseline and distribution boundaries

The Actions runners, compile/browser/system runtime, Node.js, QEMU, ARM64 musl/compiler builtins and GNU-EFI headers use **Ubuntu 26.04 LTS** packages. The Alpine stage only obtains ARM64 guest tools and their musl libraries; it does not supply host executables or libraries. Changing these guest inputs to Ubuntu would also change their loader, library paths and libc ABI, so qualify that separately from the CI host.

Use Ubuntu's maintained `qemu-system-arm` package for `virt` guests. QEMU is not independently version-pinned: [the selector](../tools/build.mbtx) validates `/usr/bin/qemu-system-aarch64` and publishes a symlink under the build directory. The executable uses its distribution's own libraries, with no private Debian library overlay. Guest jobs record its version, package revision, digest and resolved library paths so emulator changes can be distinguished from dependency changes.

The system container uses the same selection path as Actions. To compare an independently installed candidate locally, set `OPENLEPUS_QEMU` to its absolute executable path when running `moon run tools/build.mbtx -- qemu`, then use `moon run tools/run.mbtx -- test --compare` with the distribution emulator on PATH. The candidate must bring a compatible runtime; do not export another distribution's library path into the host environment.

[Issue #492](https://github.com/openlepus/openlepus/issues/492) tracks qualification and CI stability. The last passing main run before the package-manager migration and the subsequent failures all reported the same 10.0.13 package. The full wireless test also exposed a separate timing mismatch: it held a confirmation through a 30-second trial after browser POST requests acquired a 15-second deadline. Test expired confirmation identities with fresh requests after rollback; a cancelled request cannot deliver a late result. A Rescue state event and its POST acknowledgement likewise have independent delivery order.

Review [upstream releases](https://www.qemu.org/download/) and relevant stable changes when evaluating a different emulator. New CPU features, KVM support or migration features alone do not establish a benefit for the one-vCPU ARM64 TCG lab. Compare identical images, full trials, cold and warm restarts, networking, EFI, installation and recovery on each candidate. Record the previous package as a comparison baseline. BPI-R3 uses its separate [patched release manifest](../platform/boards/bpi-r3/qemu.sha256); stock `virt` qualification does not qualify MT7986.

#### Verify the compiler

```sh
moon version --all
grep '^version' "$MOON_HOME/lib/core/moon.mod"
moon build apps/manager --target-dir "$OPENLEPUS_BUILD_DIR"
```

Check that `moon version --all` lists the pinned `moonc` under `$MOON_HOME/bin` and that the build lists `openlepus/manager` with target `llvm`. The [nightly compiler](https://www.moonbitlang.com/blog/llvm-debug) prints an experimental warning even on success. If you see `LLVM backend is disabled`, check `PATH` and any existing `MOON_TOOLCHAIN_ROOT` or `MOONC_OVERRIDE` settings in your shell.

### Build targets

The [module defaults](https://docs.moonbitlang.com/en/latest/toolchain/moon/module.html#preferred-target) select LLVM for native programs and Wasm-GC for the dashboard. Standalone `.mbtx` tools default to Wasm. The build compiles the [compiler driver](../tools/driver.mbtx) for the host with LLVM so Moon and Make can invoke it directly. Use the explicit target pair in [workspace checks](#workspace-checks) to cover the shared model twice. A plain `moon test` tests that module on LLVM only.

LLVM generates machine code for MoonBit without intermediate C. The compiler driver selects the ARM64 Linux musl target for MoonBit. Clang compiles the SDK runtime and C adapters, then uses LLD for the static link.

The [cross build](../tools/build.mbtx) verifies the target packages and extracts only the AArch64 builtins archive from compiler-rt. The driver places this archive after musl to resolve operations such as long double formatting. The target sysroot is independent of the host compiler's runtime search paths. The kernel and EFI applications use their own freestanding link rules.

MoonBit describes LLVM [FFI](https://docs.moonbitlang.com/en/latest/language/ffi.html) as unsupported. Before changing the pin, verify the Linux and [EFI](firmware.md) programs in QEMU, including startup, installation and recovery. For a reproducible comparison, use [the C-backend baseline](https://github.com/openlepus/openlepus/commit/1b75f72a69ef8f520fe2f0a05ec0c4626981108a) with its own SDK setup and a separate build directory.

## Read-only demo

After [selecting the nightly SDK](#moonbit-nightly), run the demo from the repository root.

```sh
moon run tools/run.mbtx -- demo
```

Open the URL printed by the manager. Stop the demo with Ctrl+C. The host only exposes the read-only dashboard. Use the [WAN outage demonstration](testing.md#demonstrate-a-wan-outage) to inspect network behavior and the [router lab](testing.md#open-a-session) for settings changes.

## Build directory

OpenLepus uses MoonBit's default `_build/` when `OPENLEPUS_BUILD_DIR` is unset or empty. To keep a separate build, export an absolute path or a path relative to the repository root. Use a private, ignored directory such as `.local/preview`. Lab credentials, signing keys and persistent virtual disks also live here. Check what you need to keep before cleaning it.

```sh
export OPENLEPUS_BUILD_DIR=.local/preview
moon run tools/run.mbtx -- demo
```

Project tools and tests use the same setting. Direct `moon build` and `moon run` commands for workspace packages need `--target-dir "$OPENLEPUS_BUILD_DIR"` as well. Rebuild the inputs after switching directories. Build the host manager and dashboard with the same profile. The host loads the matching Wasm-GC file from `debug` or `release`, even when both exist. Tests never fall back to a different build. The installed SDK and temporary firmware workspaces keep their own internal outputs.

## Local feedback and GitHub Actions

Start with formatting, checks and tests for the affected packages. Inspect generated interfaces and exercise the changed behavior. Push a reviewable revision and use the hosted runs for integration and regression results. Continue reviewing the diff while they run. Reproduce failures locally or add a focused check when the hosted suites miss an acceptance criterion.

For a failed ARM64 case, inspect the first attempt before retrying. The [E2E timeline](../tests/e2e/host/lab/evidence.mbt) records recent guest and browser milestones on one clock per observed case. Download the job’s `e2e-*` artifact within three days or set `OPENLEPUS_E2E_EVIDENCE` to an absolute directory locally. The JSON includes host CPU, memory and I/O pressure over the last ten seconds when available. A terminated runner may leave no report.

| Run | Coverage |
| --- | --- |
| [CI](../.github/workflows/ci.yml) on pull requests, merge groups and `main` | Formatting, generated interfaces, LLVM and Wasm-GC tests and builds, [MoonBit coverage](#moonbit-coverage), tools, Chrome dashboard recovery and interface regressions |
| [ARM64 system](../.github/workflows/guest.yml) on code pull requests and merge groups | Boot the native device and check LAN recovery. Add suites for affected targets. |
| ARM64 system on code pushes to `main` | Complete device regression with 30-second trials, both EFI loaders, BPI-R3, Rescue and isolated lab fault tests |

The [rules for main](https://github.com/openlepus/openlepus/rules/29601417) require **dashboard** and **PR checks**. CI compares a PR test merge with its first parent. For a merge group it compares the group head with the event’s base SHA so ARM64 selection includes earlier queued changes. Both required checks run again on the group. Changes confined to Markdown and `docs/` skip the system tests. **PR checks** verifies that selection succeeded and that the dashboard and every selected workflow passed. An unexpected skip, cancellation or failure blocks merging.

Resolve review conversations before merging. A newer revision of the same pull request replaces its previous run. Merge groups, other pull requests, pushes and manual runs keep their own results. Report any gaps and distinguish hosted emulation from physical hardware tests.

The [guest plan](../.github/ci/guest-plan.sh) runs once in `changes` for PRs and merge groups. An empty suite list skips ARM64. The plan combines both sides of moves and all changed paths. Ordinary application changes run `smoke`. Storage changes add a wired and radio fault replay. Board, boot, shared Web, Rescue and supervision inputs select their respective suites. CI changes, shared builds and unclassified paths select the complete matrix. Check the plan summary for the selected jobs. Update the [selection tests](../tests/e2e/host/guest/plan_test.mbt) when changing the mapping.

Changes to browser POST transport, wired/wireless confirmation controls or the wireless browser scenario also select `network` with the production 30-second trial windows on pull requests and merge groups. Ordinary presentation changes retain the usual selection. Keep the full-window override even when another changed path already selected the complete matrix; an early exit must not hide timing-sensitive inputs later in the path list.

### Following checks

Use [GitHub Actions notifications](https://docs.github.com/en/subscriptions-and-notifications/how-tos/managing-github-actions-notifications) for runs you trigger. You can opt in to failure alerts only. For other contributors' runs, use the pull request's Checks tab. At a handoff, record the pull request, reviewed head, run link and who will investigate failures. Check those links when resuming work.

While [queue entry or auto-merge](../CONTRIBUTING.md#merging-a-reviewed-change) is pending, use a separate worktree for independent changes. A base advance alone requires no branch update. Follow the new group checks if GitHub rebuilds the queue. When a push cancels an older run, follow the replacement run on the latest head. Inspect the first failing job and its attempt log before rerunning a transient failure.

After merge, [CI](https://github.com/openlepus/openlepus/actions/workflows/ci.yml?query=branch%3Amain) and [ARM64 system](https://github.com/openlepus/openlepus/actions/workflows/guest.yml?query=branch%3Amain) run independently. Match results to the merge commit. Documentation-only pushes skip ARM64. On a regression, prioritize a fix or revert through the usual PR checks and replay the failing case on that revision. Defer changes that depend on the broken path. Unrelated work can continue. Verify recovery on the next complete run.

When a change needs the normal windows before merge, dispatch [ARM64 system](../.github/workflows/guest.yml) on the feature branch with `full_trials` selected or run the [full suite](testing.md#automated-checks) locally. The commands below are also useful for targeted debugging and offline review.

### ARM64 suites

Search CI logs for `e2e-ms` to compare monotonic elapsed milliseconds. Suite lines include the MoonBit test command and its build work. Nested timings identify guest fixtures by call site, routing startup by role and browser scenarios by name. Routing and installed board timers start after admission to the routing or installed guest group. The WAN lease scenario can overlap one other routing case. Setup locales and the unavailable-manager fallback use at most two independent boards per test process. The routing probe is built once per host test process. Browser sessions remain separate. These intervals overlap. Use job start and end times for runner totals.

The userspace cache key has two independent parts. The [input lists](../.github/ci/userspace-inputs.sh) separate native programs from the dashboard, pages and file lists. Both parts include module manifests, shared libraries, SDK setup, compiler driver, cross-build recipe and toolchain. Dashboard-only edits reuse matching ARM64 programs. The producer and both consumers render just the Web outputs on a Web-only miss. A missing native entry or a toolchain mismatch triggers a local build for the target. Only the producer publishes shared userspace entries. Extend the [invalidation checks](../.github/ci/test-userspace-inputs.sh) when introducing a build input.

Independent jobs restore or build the virtual kernel and the shared userspace. Independent runners package their own archives and generate their own credentials. An explicit clean kernel run selects `all`, which builds Linux once and runs the dependent suites in sequence. Standalone Rescue has its own job.

| Suite | Responsibility |
| --- | --- |
| `smoke` | Check the [standalone image](../tests/e2e/host/lan/embedded_lan_test.mbt), hard links, DHCP, DNS, HTTPS and WAN retry. Verify [lease and settings recovery](../tests/e2e/host/lan/lan_reboot_test.mbt) through a reboot during a trial. The full matrix covers these in `native`. |
| `network` | Guest restarts, wired and radio management, network trials and [startup measurements](testing.md#router-startup) |
| `bpi-r3` | Boot a microSD image and verify offline management, wired services and [watchdog recovery](testing.md#bpi-r3-watchdog-recovery) in the [MT7986 system emulator](testing.md#install-the-bpi-r3-emulator) |
| `native` | Boot the standalone image without dnsmasq. Exercise LAN scopes, DHCP delivery, DNS transport and local names, WAN renewal and interrupted trials. |
| `services` | Check native lease recovery, reservations, activity and events. Observe [real multi-call workers](../tests/service-layouts/README.md#real-provider-check) across independent restarts. Run the Linux portability probe. |
| `efi` | Pre-boot HTTP and DNS, offline first setup, signed updates, recovery slot R and [installed command profiles](../.github/ci/installed.sh) |
| `boot` | Direct EFI startup and media selection, pre-boot diagnostics, signed updates, rollback and reset |
| `media-checks` | Check [bundle boundaries and target selection](../tests/e2e/host/firmware/media_test.mbt) and [rejected writes](../tests/e2e/host/firmware/media_refusal_test.mbt) on fresh disks |
| `media` | Exercise [interrupted installs](../tests/e2e/host/firmware/media_retry_test.mbt) and [both repair slots](../tests/e2e/host/firmware/media_repair_test.mbt), then run the Linux media and Web Rescue probes |
| `install` | Chrome installation and repair, padded updates and memory bounds |
| `rescue` | Standalone diagnostics, stream capacity and heartbeat recovery |

Both LAN suites run OpenLepus DHCP and DNS together. Use the [provider comparisons](testing.md#compare-lan-roles) and [six launch controls](../tests/service-layouts/README.md#reproduce) locally to investigate a specific difference. Routine and clean builds omit those sweeps. The general routing lab still uses combined dnsmasq, and the direct EFI lab still checks radio isolation and reset. Neither fixture supplies a fallback on the device.

The [MoonBit setup action](../.github/actions/setup-moonbit/action.yml) rechecks the pinned SDK and Core archives and refreshes the registry on every run. Its setup cache includes the two Core builds and their file checksums, keyed by runner OS, architecture and both setup scripts. A separate download cache lets MoonBit resolve the current manifests while reusing available packages. A hit need not contain every dependency of every job. Inspect the job summary and compare `Downloading` with `Using cached` in the logs. Project build directories and signing material stay outside both caches.

The [ARM64 input cache](../.github/actions/arm64-inputs/action.yml) uses the system image recipes for the Ubuntu sysroot, EFI headers and Alpine guest packages. The userspace job prepares the public Alpine store before guests start. Jobs check file digests on restore and rebuild missing or damaged entries through apt or apk. Per-image file lists, identities and private disks remain local. Entries rotate daily in UTC and on recipe changes. Host QEMU and LLVM still follow the runner package checks.

Standalone Rescue waits only for suite selection. The virtual kernel and ARM64 programs build independently. The shared userspace job renders pages without packing an archive. The development guest and release sampler boot a read-only SquashFS disk built from the matching kernel tools’ staging archive. BPI-R3 uses its own kernel and can start as soon as selection and userspace are ready.

The kernel cache contains only the ARM64 image, archiver and configuration. Its key includes the toolchain packages, Linux recipe and virtual board configuration. The userspace key covers the application and library sources, assets, initramfs list, SDK setup, compiler driver, cross-build recipe and toolchain. Each runner checks its toolchain after installing dependencies and can rebuild from source on a cache miss.

Keep code used by both builds above the first `// CI:` marker in [build.mbtx](../tools/build.mbtx) or in its `shared` section. Both keys include these lines. The Linux key also includes `kernel`, and the userspace key includes `arm64`. Changes confined to QEMU, device tree checks or tests leave both keys intact. The [workflow](../.github/workflows/guest.yml) checks the section order before hashing.

The BPI-R3 suites share a verified kernel. The SD job keeps fresh cards, maintenance, Compact and same-card Rescue together. The hardware job provisions independent addresses and checks the production console, native tools and watchdog. A clean kernel run keeps both groups on a single runner. Each job caches the published Linux x86-64 archive by runner architecture and [release manifest](../platform/boards/bpi-r3/qemu.sha256). Each run verifies the archive digest, extracts and checks the executable, and probes the MT7986 machine before booting the guest. The job summary records the archive cache result. See the [installation and rollback instructions](testing.md#install-the-bpi-r3-emulator) when changing the pin.

Each board suite reuses the shared ARM64 programs and pages. On a native miss it builds just the device profile. Its own Linux cache contains the Image, SD device tree, configuration and archiver. The key includes both `kernel` and `filogic-kernel`. The public firmware download is cached separately and checked against the manifest on each build. The job generates a fresh identity and virtual card for every run.

The standalone [EFI applications](firmware.md) use verified public dependencies and separately supplied UEFI firmware. Provisioned payloads, final images, credentials and keys stay out of shared caches.

## Choose a test environment

| Question | Where to check |
| --- | --- |
| Do shared values, validation and message codecs agree? | Run the [workspace checks](#workspace-checks) on LLVM and Wasm-GC. |
| Does a component handle a gap, a live trial and a narrow screen? | Run the [Chrome fixtures](#browser-checks) with controlled observations. |
| Does a change survive a restart or restore the previous configuration? | Use the [isolated router lab](testing.md#automated-checks). Identify the [process or link](control-plane.md#what-the-dashboard-can-verify) under test. |
| Does the virtual system boot, update and recover? | Use the matching [firmware checks](firmware.md) with disposable media. |

Build the guest archives from the checkout under test. The system tests verify that their input images remain unchanged during the run. That check cannot establish which source revision produced an existing archive. Record physical hardware results separately.

## Choosing a build tool

For a host task with several steps, use a standalone `.mbtx` script and [Moonsh 0.4.0](https://github.com/openlepus/moonsh/releases/tag/v0.4.0). Run `moon update` after installing the [pinned SDK](#moonbit-nightly). The first run needs registry access to fetch missing packages. Run commands at the repository root. Pass each operation after `--`.

| Task | Script | Operations |
| --- | --- | --- |
| Prepare dependencies and build ARM64 programs | [build.mbtx](../tools/build.mbtx) | `root`, `fetch`, `qemu`, `qemu bpi-r3`, `kernel`, `kernel bpi-r3`, `arm64`, `arm64 device`, `arm64 layouts`, `arm64 probe`, `arm64 ntp`, `board-check` |
| Generate command metadata | [command-registry.mbtx](../tools/command-registry.mbtx) | `generate`, `check`, `links`, `archive`, `imports`, `dispatch`, `help` |
| Build and test firmware | [firmware.mbtx](../tools/firmware.mbtx) | `loader`, `rescue`, `http`, `dns` |
| Package releases, guests and updates | [image.mbtx](../tools/image.mbtx) | `release`, `device`, `bpi-r3`, `lab`, `factory`, `update`, `identity`, `provision`, `sign` |
| Run guests and tests | [run.mbtx](../tools/run.mbtx) | `demo`, `guest`, `wired`, `test`, `probe`, [`ntp`](testing.md#ntp-correction), [`coverage`](#moonbit-coverage) |

Local ARM64 device and guest builds group the production ELF by service.
For a release, prepare the virt kernel and QEMU with the build tool. Run
`moon run tools/image.mbtx -- release --tf-local --version test-1` to
compile, sample an isolated wired boot and relink before packaging. Use
`--hardware` instead of the TF options for a provisioned board. Keep
`startup.profile` beside the release records. To repeat the layout, pass
`--profile FILE` immediately after `release` with the same build inputs.
A fresh sample can vary with scheduling. Replay checks the object and
initial stripped ELF and skips QEMU. Provisioning still creates fresh keys.

The command registry reads `#custom.command` attributes from public functions.
It checks names, package ownership and image profiles, then emits deterministic
dispatch code, imports, help data and hard-link records. The native maintenance
image uses its `archive` output to install `/bin/lsh` and diagnostic command
hard links. Runtime dispatch uses the generated maintenance catalog for these
commands. Hardware service entries also use generated links and dispatch;
their owning packages perform privileged admission before starting a role.

A command declaration supplies its name, `bin` or `sbin` directory, `command`
or `service` kind, summary and enabled image profiles. An optional `login=true`
also selects the login form with a leading `-`; it does not create another link.
Set `shell=true` on a maintenance command whose typed handler is available to
the interactive shell; it adds the command to the generated shell dispatcher
and completion list. Service roles and the login shell cannot set this flag.
Packages selected by the shell catalog must be importable by `openlepus/services`
without dependency cycles.
Handlers are public functions accepting `Array[String]` and returning `Int32`,
either synchronously or asynchronously. Zero means success; the handler owns
its other exit codes. Errors and cancellation propagate to the caller. Generated
dispatch returns `None` for an unknown name and returns 64 when the caller's
service gate rejects a role. The gate checks the candidate invocation; each
service handler must independently verify its executable, parent, privileges,
arguments and lock before I/O. Generated code does not authenticate a process.
See the [shell command](../services/shell/command.mbt), [diagnostic adapters](../services/diagnostics/command.mbt)
and [DHCP service adapter](../apps/daemons/dhcpd/command.mbt) for declarations.

```sh
moon run tools/command-registry.mbtx --target native -- archive maintenance apps services
```

Regenerate the checked-in catalogs after changing a command declaration; use
`check` in place of `generate` to verify that they are current without writing:

```sh
for profile in production development maintenance; do
  moon run tools/command-registry.mbtx --target native -- generate "$profile" "apps/network/command_catalog/$profile" apps services
done
moon run tools/command-registry.mbtx --target native -- generate-shell services/shell/commands apps services
moon run tools/command-registry.mbtx --target native -- generate-shell-development services/shell/commands_development apps services
```

Pass `--help` after `--` to see the subcommands. Select the same SDK in `MOON_HOME` and `PATH` for `build.mbtx -- arm64`. The [compiler driver](../tools/driver.mbtx) runs as a native executable.

Build the plan in a `pipeline` function. A helper such as [`report`](../tools/run.mbtx) captures its inputs and returns an `async () -> Unit` closure. Use `let Step(write) = sh.stage("Report coverage")[report(sh, build, output)]` to name the step and defer reading the traces until the tests finish. Use `@sh.task(name, work)` to turn a closure directly into a plan. Compose steps with `+` for prerequisites and `&` for independent work. Submit the resulting plan once at the entry point.

### Inspect a plan

Put one of `--preview`, `--mermaid` or `--dot` before the subcommand to inspect it without running any steps. An optional `--jobs N` follows the output flag and limits the current plan's concurrency. Pass a positive decimal integer.

```sh
moon run tools/build.mbtx -- --preview qemu
moon run tools/build.mbtx -- --preview --jobs 2 kernel
moon run tools/build.mbtx -- --mermaid arm64 layouts
moon run tools/build.mbtx -- --dot arm64 guest
moon run tools/firmware.mbtx -- --preview rescue --direct
moon run tools/image.mbtx -- --mermaid factory --direct
moon run tools/run.mbtx -- --preview probe rescue
moon run tools/run.mbtx -- --mermaid test --compare
```

A preview shows groups and hides interpolated arguments. The graph shows the dependencies of the same plan used for execution. In `layouts`, the observer and cross compiler both depend on the same sysroot and [native compiler drivers](../tools/driver.mbtx). Each shared step runs once. The independent observation module can build while the service compiler prepares its adapted copy of Core. The guest plan waits for the dashboard and stripped programs before rendering pages. Use `refresh()` for a distinct invocation, as in the checksum checks before and after a system trial.

Build and firmware plans default to `JOBS` or four workers. Image plans default to four workers and the other plans to two. Subprocesses may run their own workers. The build tool verifies cached bytes and stages each download beside its destination. Downloads can overlap. Extraction into a shared directory follows manifest order. Keep private images, setup cards and keys together until the whole build can be published. Give concurrent builds separate output directories so that only one process publishes a given set of images.

Use strings and arrays for interpolated arguments and keep secrets out of stage labels. Use [Core process commands](https://github.com/moonbitlang/core/blob/main/async/MIGRATION.md#shell) for binary I/O and explicit child lifetimes. The generated QEMU launcher sets the emulator's private library path and uses `exec` to preserve the process ID.

## Workspace checks

The [workspace](../moon.work) includes the shared model and Web libraries. The [device baseline](baseline.md) records the separate firmware builds, supported profiles, historical consumers and comparison results. LLVM and Wasm-GC share the model. A target-specific build skips modules that do not support that target. The firmware builds its own workspaces as described in [Firmware](firmware.md).

The [model import check](../tests/e2e/host/services/model_imports_test.mbt) reads both package graphs from the pinned SDK immediately after checking the workspace. It inspects production imports, including Core, and excludes test dependencies. Decisions can use other model packages and the listed Core data types and codecs. Keep the UI downstream. Only [Netlink](../libs/model/netlink/moon.pkg) uses the external wire, route and tracker packages. Check their imports too. Review new dependencies for side effects before extending these lists.

```sh
moon fmt --check
moon fmt --check tools/*.mbtx
for tool in tools/*.mbtx; do
  moon check "$tool" --deny-warn
done
build_dir=$(moon run tools/build.mbtx -- root)
moon check --target llvm,wasm-gc --deny-warn --target-dir "$build_dir"
OPENLEPUS_BUILD_DIR="$build_dir" moon run tools/e2e.mbtx -- model-imports
moon test apps/manager/internal/artifacts --release --deny-warn --target-dir "$build_dir"
for tool in tools/{build,command-registry,firmware,image,run}.mbtx; do
  moon test "$tool" --deny-warn
done
moon run tools/run.mbtx -- coverage
moon build apps/manager apps/manager/fixture apps/init/{lab,device} apps/network/{lab,device} apps/manager/guest apps/dashboard --deny-warn --target-dir "$build_dir"
```

Review changes to `pkg.generated.mbti` after checking both targets. The compiler generates these interfaces. Keep platform-specific imports out of the shared model.

### Protocol proofs

The required **dashboard** job runs Z3 4.13.3 on every pull request. Pushes to
`main` also run cvc5 1.3.1 in that job. Repeat either check from the repository
root with the [pinned SDK](#moonbit-nightly), `curl`, `sha256sum` and `unzip`.
Both archives target x86-64 Linux. The Z3 build targets glibc 2.35.

```sh
moon run tools/prove.mbtx --target native --deny-warn -- z3
moon run tools/prove.mbtx --target native --deny-warn -- cvc5
```

The [runner](../tools/prove.mbtx) verifies the archive digest before extraction.
It runs `moon prove` in module mode with the SDK's bundled Why3 and checks the
generated solver path, version and `MoonBit_Auto` strategy. Each invocation
uses a fresh directory because Why3 can reuse an absolute solver path after
`PATH` changes. The runner prints the configuration and removes the directory.
Packages run serially. For cvc5 the runner discovers the SDK configuration
with a separate probe, limits Why3 to two simultaneous prover processes and
checks the full inventory in a fresh build. Per-goal budgets stay unchanged.

Add each new proof package to `required` in the runner and update the inventory
below. A missing, disabled, empty or unsuccessful package fails the check.
The log reports source lines beginning with `proof_ensure:`, valid goals,
timeouts and elapsed proof time. Multiple clauses can share one goal. Why3 can
also split it differently from one run to the next. Review the properties
themselves when coverage changes.

If solvers disagree, compare the same revision and generated settings, then
locate the failing package and source condition. A timeout leaves the claim
open. Reproduce a suspected violation with a minimal input before reporting
a defect. For a focused run with your own solver on `PATH`, pass a package
path after `prove`, for example `service` for trial deadlines.

```sh
(cd libs/model && MOON_WORK=off moon prove service --deny-warn)
```

The verifier models mathematical integers. Keep tests for machine arithmetic
and byte operations, including wrapping clock differences.

### Verification inventory

Use [design for verification](architecture.md#decisions-and-evidence) when a transition changes. Prove the production function. State which inputs the caller validates, where that check lives and which effects remain trusted. If a smaller model is necessary, map its states, events and actions to production and show that the mapping preserves each step. Record any missing correspondence. Avoid unproved axioms, preconditions that exclude reachable failures and postconditions that admit an incorrect result.

Update the affected row with the change. Distinguish individual decision contracts from proofs of initialization and preservation over a sequence. Include new proofs in the [required CI job](../.github/workflows/ci.yml), extending its module list if necessary. Keep the [reference cases](protocols.md) and [independent tests](testing.md#refactoring-tests) for the remaining obligations.

| Owner and production source | What the current contracts establish | What remains to verify |
| --- | --- | --- |
| DHCPv4 [lease engine](../libs/model/service/dhcp/engine.mbt) and [store](../libs/model/service/dhcp/store.mbt) | [Production rules](../libs/model/service/dhcp/rules/) cover reply size, ARP timing, expiry guards, renewal, retries and stale work. [Table functions](../libs/model/service/dhcp/internal/table/) prove bounded growth, search, insertion, editing, compaction and restore admission. [Transition proofs](dhcp-verification.md#client-invariant) cover two-address client uniqueness, grant authority and retirement under explicit caller assumptions. | Check [storage and dispatch](dhcp-verification.md). See [rollover and record spacing regressions](dhcp-verification.md#counterexamples). Keep [restart tests](../tests/e2e/host/lan/lease_recovery_test.mbt). |
| DHCPv4 [Linux owner](../apps/daemons/internal/dhcp_worker/worker.mbt) | [Checkpoint and recovery](dhcp-verification.md#publication-and-recovery) cover effect ordering, cancellation, last packet checks and deadline arithmetic. | Check actual completion identity, durable I/O, scope tags and restart with [independent clients](../tests/e2e/host/lan/lease_recovery_test.mbt). [Rescue](../apps/rescue/server/dhcp.mbt) is volatile. |
| DHCPv4 [client](../libs/model/service/dhcp/client_state.mbt) | [Acquisition](../libs/model/service/dhcp/rules/acquisition.mbt) expires at 60,000 elapsed ms. A [finite lease](../libs/model/service/dhcp/rules/expiry.mbt) expires at equality. An absent deadline never expires. | Test [stale replies and retransmission](../libs/model/service/dhcp/client_state_test.mbt), machine arithmetic, transport replacement and [real packet delivery](../tests/e2e/host/lan/dhcpclient_test.mbt). |
| DNS [framing](../libs/model/service/dns/rules/length.mbt) and [forwarding](../libs/model/service/dns/rules/forward.mbt) | Check frame bounds, decoded response correlation, clock headroom, expiry before decoding and whole-second TTL aging. A positive wait requires an active attempt in the current generation, a nonregressing clock and at most 30,000 ms left. [Count invariants](../libs/model/service/dns/rules/forward.mbtp) cover empty tables, admission, removal, eviction and slot reuse. | The [forwarder](../libs/model/service/dns/forward.mbt) supplies generation, object membership and actual array counts. Test [framing](../libs/model/service/dns/tcp_test.mbt), [replacement and concurrent IDs](../libs/model/service/dns/forward_test.mbt), [wire TTLs](../libs/model/service/dns/cache_test.mbt) and [connected peers](../tests/e2e/host/lan/dns_forwarder_test.mbt). |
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
| [Subscription decisions](../libs/model/service/subscription.mbt) | The receiver rejects gaps, repeats and wraparound. Only a snapshot can start a connection or batch, restore a lost baseline or regain controller authority. The producer and consumer agree given the same baseline and recovery flags. A missing or stale controller is read-only even when storage permits a retry. | [Feed](../services/feed/subscription.mbt) and [client](../apps/dashboard/subscription/client.mbt) supply the baseline, recovery flag and session identity. Check [selection-only retries](../apps/dashboard/subscription/client_wbtest.mbt), [finite batches](../apps/dashboard/subscription/events.mbt), topic coverage, [command restrictions](../libs/model/ui/actions.mbt) and [browser behavior](../tests/e2e/browser/ui/interface_test.mbt). The producer still increments UInt64 revisions. Assume timer and session IDs are distinct while old callbacks can arrive. A batch boundary clears the delta baseline but leaves the previous display under its existing freshness deadline. |
| [IPv4 and UDP](../libs/model/packet/ipv4.mbt) | The packet helper has no solver contract. The receive paths enforce header bounds before taking views. | Check [odd lengths, overflow, fragmentation and independent checksums](../libs/model/packet/ipv4_test.mbt) and [VLAN isolation](../tests/zephyr/README.md#p10-independent-vlan-services). |
| [DNS snapshot](../services/router/snapshot.mbt) | The asynchronous read order, ownership checks and cancellation remain outside the proof. | [Replay](../services/router/dns_wbtest.mbt) a failed save, controller loss, rollback and a reused worker PID. Verify network behavior before and after reconnect with [LAN clients](../tests/e2e/host/bpi_r3/lan_test.mbt). |
| Service [probe](../libs/model/service/probe/probe.mbt) | The delayed reply is due for elapsed values in `[200, 2³¹)` ms. | Check [wrapping subtraction](../libs/model/service/probe/probe_test.mbt) and [client exchanges](../tests/e2e/host/services/service_probe_test.mbt). |

### MoonBit coverage

Both READMEs show [Coveralls](https://coveralls.io/github/openlepus/openlepus?branch=main) **line coverage** on `main`, rounded to a whole percent. [MoonBit](https://docs.moonbitlang.com/en/latest/toolchain/moon/coverage.html) exports line counts for Coveralls and measures **branch coverage** in its own reports. One line can contain several branches. The [CI summary](https://github.com/openlepus/openlepus/actions/workflows/ci.yml) shows both totals and breaks down branch coverage by module. Shared branches count once across LLVM and Wasm-GC.

Run `moon run tools/run.mbtx -- coverage` from the repository root and open `coverage/index.html` under the [build directory](#build-directory) for a file-by-file view. Keep this report local because it includes source code. The [tool](../tools/run.mbtx) runs both targets once with `--enable-coverage` and reads only their traces and fresh logs in the adjacent `coverage-tests/` directory. CI uses `--ci` to skip HTML. No badge file needs to be committed.

The [CI workflow](../.github/workflows/ci.yml) publishes the line report automatically on pushes to the public upstream `main` branch. It uses the workflow's read-only GitHub token. Pull requests, forks and private repositories skip the upload.

If the badge looks stale, compare `commit_sha` in the [latest Coveralls report](https://coveralls.io/github/openlepus/openlepus.json?branch=main) with the commit from the latest [CI run on main](https://github.com/openlepus/openlepus/actions/workflows/ci.yml?query=branch%3Amain). Check **Publish line coverage to Coveralls** even if CI passed. An upload failure produces a warning. To retry, select **Run workflow** on `main`.

Chrome and ARM64 system tests run separately. For example, a forwarding path can pass in QEMU and still show zero hits in this report. The measurement covers only the [workspace](../moon.work) modules and excludes the separate firmware builds.

## Browser checks

Install Node.js 22 or newer, npm and the stable Chrome channel, then run the commands below after building the manager and dashboard. The browser dependency is pinned in the [lockfile](../tests/e2e/package-lock.json). The tests start and stop their own services on loopback.

The [E2E launcher](../tools/e2e.mbtx) runs the [Native supervisor](../tools/browser.mbtx) in a private Linux process group using `setsid`. The supervisor starts the Manager or [Rescue HTTP fixture](../tests/e2e/rescue-fixture/main.mbt) on loopback. The [Playwright tests](../tests/e2e/browser/rescue-subscription/rescue_test.mbt) use `moon test --target js`. A dedicated Playwright request context sends control messages outside the page and its trace. Rescue stalls before the headers, before the first event or after eight Wasm bytes.

Run `moon update` once to refresh the registry. To check the server independently, run `moon -C tests/e2e/rescue-fixture test --deny-warn`. To select one Chrome case, run `moon run tools/e2e.mbtx -- rescue-subscription --filter "*snapshot zh-CN"`.

```sh
npm ci --prefix tests/e2e --ignore-scripts --no-audit --no-fund
build_dir=$(moon run tools/build.mbtx -- root)
moon run apps/manager/build_pages --target-dir "$build_dir"
moon build apps/dashboard/diagnostics apps/dashboard/recovery --target wasm-gc --release --target-dir "$build_dir"
moon run tools/e2e.mbtx -- rescue-subscription
moon run tools/e2e.mbtx -- tools
moon run tools/e2e.mbtx -- dashboard
moon run tools/e2e.mbtx -- interface
```

The [fixture](../apps/manager/fixture/main.mbt) uses a synthetic host with a fixed uptime and memory sample. It exercises the same manager as the demo. Use it when working on layout or protocol changes without exposing your host's readings.

The [interface tests](../tests/e2e/browser/ui/interface_test.mbt) run the generated system page and Wasm client in Chrome with an in-memory feed. The current fixtures use `en` and `zh-CN` to check compact and wide layouts, live traffic inspection, trial prompts and draft preservation. Choose [resource and usage checks](i18n.md#acceptance-criteria) by behavior. New OS scenarios need no fixed language pair. Use the [interface guidelines](interface.md#review-a-change) for manual checks.

## Visual assets

The [brand directory](../assets/brand/) holds the SVG masters. The dashboard and pre-boot renderer both load the compact [WebP symbol](../apps/dashboard/public/mark.webp). Keep the mark legible on both themes. All runtime assets must work offline.
